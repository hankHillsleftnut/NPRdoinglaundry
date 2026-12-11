/**
 * The OAuth return (`GET /integrations/:providerId/connect/callback`) over HTTP, on real tables (B70 and
 * the review of #410). One Google consent covers four sources; each one the person granted gets its
 * connection, its credentials and its first read. What this file holds the route to:
 *   - the app is told `syncing` when at least one member connected, `error` when none did;
 *   - a member the person did not grant gets no row and no brain call;
 *   - a member that failed leaves no row saying `action_required` with nothing queued: whatever the app
 *     is told, the sources list (sources/map.ts) says the same thing about every row;
 *   - Gmail, on its own switch while Google verification is pending, connects only for a user the switch
 *     covers (SOURCE_CONNECT_GMAIL=true for everyone, or SOURCE_CONNECT_GMAIL_USERS listing the id).
 */
import assert from 'node:assert/strict';
import { createHash, randomBytes } from 'node:crypto';
import type { AddressInfo } from 'node:net';
import test, { after, before } from 'node:test';
import express from 'express';
import { config } from '../src/utils/config.js';
import { INTEGRATION_CATALOG } from '../src/services/integration-catalog.js';
import { toSource } from '../src/sources/map.js';
import type { SourceConnection } from '../src/sources/store.js';
import { AGENT_INTEGRATION_TABLES_SQL } from './support/agent-tables.js';
import { freshDatabase, insertUser, type PGlite } from './support/database.js';

// Providers snapshot config at module load; use invented credentials before loading the route.
Object.assign(config.integrations, { googleClientId: 'test-google-client', googleClientSecret: 'test-google-secret' });
const { createOauthCallbackRouter } = require('../src/routes/integrations.js') as typeof import('../src/routes/integrations.js');
type Deps = import('../src/routes/integrations.js').OauthCallbackDeps;

const G = 'https://www.googleapis.com/auth/';
const IDENTITY = `openid ${G}userinfo.email`;
const SCOPE = { google_docs: `${G}drive.readonly ${G}documents.readonly`, gmail: `${G}gmail.readonly`, youtube: `${G}youtube.readonly`, google_calendar: `${G}calendar.readonly` } as const;
type Member = keyof typeof SCOPE;
const MEMBERS = Object.keys(SCOPE) as Member[];
const scopeFor = (members: readonly Member[]) => [IDENTITY, ...members.map((m) => SCOPE[m])].join(' ');
const ACCESS = 'access-token-never-logged';
const REFRESH = 'refresh-token-never-logged';

let db: PGlite;
before(async () => {
  db = await freshDatabase();
  await db.exec(AGENT_INTEGRATION_TABLES_SQL);
  await db.exec(`CREATE TABLE integration_oauth_states (
    id uuid PRIMARY KEY DEFAULT uuid_generate_v4(), user_id uuid NOT NULL REFERENCES users(id),
    provider_id text NOT NULL, state_hash text NOT NULL UNIQUE, code_verifier text NOT NULL,
    redirect_uri text NOT NULL, expires_at timestamptz NOT NULL, consumed_at timestamptz
  )`);
});
after(async () => {
  delete process.env.SOURCE_CONNECT_GMAIL;
  delete process.env.SOURCE_CONNECT_GMAIL_USERS;
  await db?.close();
});

/** The few PostgREST calls the route makes, run on the test database: filters, one row or none, `{ data, error }`. */
function postgrest(target: PGlite): Deps['db'] {
  const from = (table: string) => {
    assert.ok(['integration_oauth_states', 'integration_connections'].includes(table), `unexpected table ${table}`);
    const column = (name: string) => { assert.match(name, /^[a-z_]+$/); return name; };
    let op: 'select' | 'insert' | 'update' | 'delete' = 'select';
    let values: Record<string, unknown> = {};
    let one: 'single' | 'maybe' | null = null;
    const filters: Array<[string, string, unknown]> = [];
    const run = async () => {
      const params: unknown[] = [];
      const bind = (value: unknown) => { params.push(value); return `$${params.length}`; };
      const keys = Object.keys(values).map(column);
      let sql = op === 'insert' ? `INSERT INTO ${table} (${keys.join(',')}) VALUES (${keys.map((k) => bind(values[k])).join(',')})`
        : op === 'update' ? `UPDATE ${table} SET ${keys.map((k) => `${k}=${bind(values[k])}`).join(',')}`
        : op === 'delete' ? `DELETE FROM ${table}` : `SELECT * FROM ${table}`;
      const where = filters.map(([name, how, value]) => (how === 'is null' ? `${column(name)} IS NULL` : `${column(name)} ${how} ${bind(value)}`));
      if (op !== 'insert' && where.length) sql += ` WHERE ${where.join(' AND ')}`;
      if (op !== 'select') sql += ' RETURNING *';
      try {
        const { rows } = await target.query<Record<string, unknown>>(sql, params);
        if (one === 'single') return rows.length === 1 ? { data: rows[0], error: null } : { data: null, error: { message: 'not exactly one row' } };
        if (one === 'maybe') return { data: rows[0] ?? null, error: null };
        return { data: rows, error: null };
      } catch (err) {
        return { data: null, error: { message: err instanceof Error ? err.message : 'query failed' } };
      }
    };
    const query = {
      select() { return query; },
      insert(row: Record<string, unknown>) { op = 'insert'; values = row; return query; },
      update(row: Record<string, unknown>) { op = 'update'; values = row; return query; },
      delete() { op = 'delete'; return query; },
      eq(name: string, value: unknown) { filters.push([name, '=', value]); return query; },
      gt(name: string, value: unknown) { filters.push([name, '>', value]); return query; },
      is(name: string, value: null) { assert.equal(value, null); filters.push([name, 'is null', null]); return query; },
      single() { one = 'single'; return query; },
      maybeSingle() { one = 'maybe'; return query; },
      then<A, B>(resolve: (value: Awaited<ReturnType<typeof run>>) => A, reject?: (reason: unknown) => B) { return run().then(resolve, reject); },
    };
    return query;
  };
  return { from } as unknown as Deps['db'];
}

interface Run {
  /** What Google says was granted; undefined sends no scope list at all. */
  granted?: string;
  /** Members whose credentials the brain refuses to store. */
  storeFails?: Member[];
  /** Members whose first read the brain cannot queue. */
  syncFails?: Member[];
  /** Rows that exist before the person returns, with their status. */
  existing?: Partial<Record<Member, string>>;
  /** Which source's connect button started this (the state row's provider). */
  asked?: Member;
  /** Gmail's switch: on for everyone (the default here), off, or on for this user's id only. */
  gmail?: 'on' | 'off' | 'listed' | 'listedOther';
}

async function comeBack(run: Run) {
  const user = await insertUser(db);
  const asked = run.asked ?? 'google_docs';
  const gmail = run.gmail ?? 'on';
  process.env.SOURCE_CONNECT_GMAIL = gmail === 'on' ? 'true' : '';
  process.env.SOURCE_CONNECT_GMAIL_USERS = gmail === 'listed' ? ` someone-else, ${user.toUpperCase()} ` : gmail === 'listedOther' ? 'someone-else' : '';
  for (const [member, status] of Object.entries(run.existing ?? {})) {
    await db.query(`INSERT INTO integration_connections (user_id, provider_id, collection_mode, status) VALUES ($1, $2, 'oauth_api', $3)`, [user, member, status]);
  }
  const state = randomBytes(32).toString('base64url');
  await db.query(
    `INSERT INTO integration_oauth_states (user_id, provider_id, state_hash, code_verifier, redirect_uri, expires_at) VALUES ($1, $2, $3, 'verifier', $4, NOW() + interval '10 minutes')`,
    [user, asked, createHash('sha256').update(state).digest('hex'), `https://api.test/integrations/${asked}/connect/callback`],
  );
  const memberOf = async (connectionId: string) => (await db.query<{ provider_id: Member }>('SELECT provider_id FROM integration_connections WHERE id = $1', [connectionId])).rows[0]!.provider_id;
  const stored: Member[] = [];
  const queued: Member[] = [];
  const tokenCalls: string[] = [];
  const deps: Deps = {
    db: postgrest(db),
    fetch: (async (url: unknown) => {
      tokenCalls.push(String(url));
      return new Response(JSON.stringify({ access_token: ACCESS, refresh_token: REFRESH, expires_in: 3600, ...(run.granted !== undefined ? { scope: run.granted } : {}) }), { status: 200 });
    }) as typeof fetch,
    // The brain's two calls: the credentials are kept against the connection, then the first read is queued as a job.
    storeCredentials: async (connectionId, body) => {
      const member = await memberOf(connectionId);
      assert.equal(body.userId, user);
      assert.deepEqual((body.credentials as { access_token: string }).access_token, ACCESS);
      if (run.storeFails?.includes(member)) throw new Error(`brain refused ${ACCESS}`);
      stored.push(member);
    },
    requestSync: async (connectionId, userId) => {
      const member = await memberOf(connectionId);
      assert.equal(userId, user);
      if (run.syncFails?.includes(member)) throw new Error(`queue down ${REFRESH}`);
      await db.query(`INSERT INTO integration_jobs (connection_id, job_type, status) VALUES ($1, 'initial_backfill', 'queued')`, [connectionId]);
      queued.push(member);
      return { jobId: 'job', status: 'queued' } as unknown as Awaited<ReturnType<Deps['requestSync']>>;
    },
  };
  const app = express();
  app.use('/integrations', createOauthCallbackRouter(deps));
  const server = app.listen(0, '127.0.0.1');
  await new Promise<void>((resolve) => server.once('listening', () => resolve()));
  const logged: string[] = [];
  const original = { error: console.error, warn: console.warn };
  console.error = (...args: unknown[]) => { logged.push(args.map(String).join(' ')); };
  console.warn = (...args: unknown[]) => { logged.push(args.map(String).join(' ')); };
  let location: URL;
  try {
    const { port } = server.address() as AddressInfo;
    const res = await fetch(`http://127.0.0.1:${port}/integrations/${asked}/connect/callback?state=${state}&code=one-time-code`, { redirect: 'manual' });
    assert.equal(res.status, 302);
    location = new URL(res.headers.get('location')!);
  } finally {
    Object.assign(console, original);
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
  // The rows as the sources list reads them (store.ts: the row, its sync state, its waiting or running reads).
  const { rows } = await db.query<{ id: string; provider_id: Member; status: string; disconnected_at: string | null }>(
    'SELECT id, provider_id, status, disconnected_at FROM integration_connections WHERE user_id = $1', [user]);
  const connections = await Promise.all(rows.map(async (row) => ({
    ...row, integration_sync_states: null, hasData: false,
    integration_jobs: (await db.query<{ status: string; created_at: Date; updated_at: Date }>(
      `SELECT status, created_at, updated_at FROM integration_jobs WHERE connection_id = $1 AND status IN ('queued', 'leased', 'running')`, [row.id]))
      .rows.map((job) => ({ status: job.status, created_at: new Date(job.created_at).toISOString(), updated_at: new Date(job.updated_at).toISOString() })),
  } satisfies SourceConnection)));
  const shown = Object.fromEntries(MEMBERS.map((member) => {
    const source = toSource(INTEGRATION_CATALOG.find((e) => e.id === member)!, connections.find((c) => c.provider_id === member) ?? null, 'UTC', true);
    return [member, source.problem ? `${source.status}: ${source.problem}` : source.status];
  })) as Record<Member, string>;
  const consumed = (await db.query<{ n: number }>('SELECT count(*)::int AS n FROM integration_oauth_states WHERE user_id = $1 AND consumed_at IS NOT NULL', [user])).rows[0]!.n;
  return {
    told: location.searchParams.get('status'), provider: location.searchParams.get('provider'), redirect: `${location.protocol}//${location.host}`,
    stored: stored.sort(), queued: queued.sort(), connections, shown, logged, consumed, tokenCalls,
    stored_status: Object.fromEntries(connections.map((c) => [c.provider_id, c.status])) as Partial<Record<Member, string>>,
    /** The review's finding, as a check: a row at action_required with no read waiting. */
    stranded: connections.filter((c) => c.status === 'action_required' && c.integration_jobs.length === 0).map((c) => c.provider_id),
  };
}

const noSecrets = (logged: string[]) => assert.ok(logged.every((line) => !line.includes(ACCESS) && !line.includes(REFRESH) && !line.includes('one-time-code') && !line.includes(G)), 'no token, code or scope in the log');

test('every member granted and stored: the app is told syncing, and every row reads syncing', async () => {
  for (const granted of [scopeFor(MEMBERS), undefined]) {
    const r = await comeBack({ granted });
    assert.deepEqual([r.told, r.provider, r.redirect], ['syncing', 'google_docs', 'retrospect://integration-connected']);
    assert.deepEqual(r.stored, [...MEMBERS].sort());
    assert.deepEqual(r.queued, [...MEMBERS].sort());
    assert.deepEqual(r.shown, { google_docs: 'syncing', gmail: 'syncing', youtube: 'syncing', google_calendar: 'syncing' });
    assert.deepEqual(r.stranded, []);
    assert.equal(r.consumed, 1, 'the state is spent');
    assert.deepEqual(r.tokenCalls, ['https://oauth2.googleapis.com/token']);
    assert.deepEqual(r.logged, []);
  }
});

test('Gmail left unticked: Gmail gets no row and no brain call; the other three connect', async () => {
  const r = await comeBack({ granted: scopeFor(['google_docs', 'youtube', 'google_calendar']), asked: 'google_calendar' });
  assert.deepEqual([r.told, r.provider], ['syncing', 'google_calendar']);
  assert.deepEqual(r.stored, ['google_calendar', 'google_docs', 'youtube']);
  assert.deepEqual(r.shown, { google_docs: 'syncing', gmail: 'notConnected', youtube: 'syncing', google_calendar: 'syncing' });
  assert.equal(r.stored_status.gmail, undefined);
  assert.deepEqual(r.stranded, []);
  assert.deepEqual(r.logged, ['[integrations] OAuth callback: not granted, left unconnected: gmail']);
});

test('Gmail switched off: Google returns the Gmail permission, but only the other three connect', async () => {
  for (const gmail of ['off', 'listedOther'] as const) {
    const r = await comeBack({ granted: scopeFor(MEMBERS), asked: 'google_calendar', gmail });
    assert.deepEqual([r.told, r.provider], ['syncing', 'google_calendar']);
    assert.deepEqual(r.stored, ['google_calendar', 'google_docs', 'youtube']);
    assert.deepEqual(r.queued, ['google_calendar', 'google_docs', 'youtube']);
    assert.equal(r.stored_status.gmail, undefined, 'no Gmail row');
    assert.deepEqual(r.stranded, []);
    assert.deepEqual(r.logged, ['[integrations] OAuth callback: not switched on for this user, left unconnected: gmail']);
  }
});

test('Gmail switched on for this user only (listed id, any case): all four connect', async () => {
  const r = await comeBack({ granted: scopeFor(MEMBERS), asked: 'google_calendar', gmail: 'listed' });
  assert.equal(r.told, 'syncing');
  assert.deepEqual(r.stored, [...MEMBERS].sort());
  assert.deepEqual(r.logged, []);
});

test('only Gmail granted, and Gmail switched off: nothing connects and the app is told error', async () => {
  const r = await comeBack({ granted: scopeFor(['gmail']), gmail: 'off' });
  assert.equal(r.told, 'error');
  assert.deepEqual([r.stored, r.connections], [[], []]);
  assert.equal(r.logged.at(-1), '[integrations] OAuth callback failed: Only switched-off members were granted');
});

// Review of #410, finding 1: a member that got its row but not its credentials or its first read.
test('partial success: the app is told syncing, and no failed member is left at action_required with nothing queued', async () => {
  const r = await comeBack({
    granted: scopeFor(MEMBERS),
    storeFails: ['gmail', 'google_calendar'], // gmail: a row this return creates; calendar: was connected before
    syncFails: ['youtube'], // youtube: an earlier connect never finished (action_required)
    existing: { youtube: 'action_required', google_calendar: 'connected' },
  });
  assert.equal(r.told, 'syncing', 'google_docs connected');
  assert.deepEqual(r.stored, ['google_docs', 'youtube']);
  assert.deepEqual(r.queued, ['google_docs']);
  assert.deepEqual(r.stranded, [], 'the finding: nothing says "sign in again" while the app was told syncing');
  assert.deepEqual(r.stored_status, { google_docs: 'action_required', youtube: 'error', google_calendar: 'connected' }, 'the created row is gone; the stale one is error; the working one is untouched');
  assert.deepEqual(r.shown, { google_docs: 'syncing', gmail: 'notConnected', youtube: 'needsYou: stopped reading', google_calendar: 'connected' });
  assert.equal(r.logged.length, 1);
  assert.match(r.logged[0]!, /^\[integrations\] OAuth callback: 3 of 4 members failed: (gmail|youtube|google_calendar)(,(gmail|youtube|google_calendar)){2}$/);
  noSecrets(r.logged);
  assert.equal(r.consumed, 1);
});

test('a created row whose first read could not be queued is removed too, with what the brain stored for it', async () => {
  const r = await comeBack({ granted: scopeFor(['gmail', 'youtube']), syncFails: ['gmail'] });
  assert.equal(r.told, 'syncing');
  assert.deepEqual(r.stored, ['gmail', 'youtube'], 'gmail got as far as its credentials');
  assert.deepEqual(r.stored_status, { youtube: 'action_required' });
  assert.deepEqual(r.shown, { google_docs: 'notConnected', gmail: 'notConnected', youtube: 'syncing', google_calendar: 'notConnected' });
  assert.deepEqual(r.stranded, []);
});

test('none granted: the app is told error; no row, no brain call, the state is spent', async () => {
  const r = await comeBack({ granted: IDENTITY });
  assert.deepEqual([r.told, r.provider], ['error', 'google_docs']);
  assert.deepEqual([r.stored, r.queued, r.connections], [[], [], []]);
  assert.equal(r.consumed, 1);
  assert.deepEqual(r.logged, [
    '[integrations] OAuth callback: not granted, left unconnected: google_docs,gmail,youtube,google_calendar',
    '[integrations] OAuth callback failed: No requested permission was granted',
  ]);
});

test('all failed: the app is told error, and every row is as honest as before the return', async () => {
  const fresh = await comeBack({ granted: scopeFor(MEMBERS), storeFails: [...MEMBERS] });
  assert.equal(fresh.told, 'error');
  assert.deepEqual([fresh.stored, fresh.queued, fresh.connections], [[], [], []], 'the rows this return created are gone');
  assert.deepEqual(fresh.shown, { google_docs: 'notConnected', gmail: 'notConnected', youtube: 'notConnected', google_calendar: 'notConnected' });
  noSecrets(fresh.logged);
  assert.equal(fresh.logged.at(-1), '[integrations] OAuth callback failed: Every member failed to connect');

  const again = await comeBack({
    granted: scopeFor(MEMBERS), syncFails: [...MEMBERS],
    existing: { google_docs: 'action_required', gmail: 'expired', youtube: 'error', google_calendar: 'connected' },
  });
  assert.equal(again.told, 'error');
  assert.deepEqual(again.stored_status, { google_docs: 'error', gmail: 'expired', youtube: 'error', google_calendar: 'connected' });
  assert.deepEqual(again.stranded, []);
  assert.deepEqual(again.shown, {
    google_docs: 'needsYou: stopped reading', gmail: 'needsYou: needs you to sign in again', youtube: 'needsYou: stopped reading', google_calendar: 'connected',
  });
  noSecrets(again.logged);
});

test('a missing, unknown or spent state changes nothing', async () => {
  const app = express();
  let brain = 0;
  app.use('/integrations', createOauthCallbackRouter({
    db: postgrest(db), fetch: (async () => { throw new Error('the provider must not be called'); }) as typeof fetch,
    storeCredentials: async () => { brain++; }, requestSync: async () => { brain++; return {} as Awaited<ReturnType<Deps['requestSync']>>; },
  }));
  const server = app.listen(0, '127.0.0.1');
  await new Promise<void>((resolve) => server.once('listening', () => resolve()));
  try {
    const { port } = server.address() as AddressInfo;
    const before = (await db.query<{ n: number }>('SELECT count(*)::int AS n FROM integration_connections')).rows[0]!.n;
    for (const query of ['', '?state=only', '?code=only', `?state=${randomBytes(32).toString('base64url')}&code=c`]) {
      const res = await fetch(`http://127.0.0.1:${port}/integrations/google_docs/connect/callback${query}`, { redirect: 'manual' });
      assert.equal(res.status, 400);
    }
    assert.equal(brain, 0);
    assert.equal((await db.query<{ n: number }>('SELECT count(*)::int AS n FROM integration_connections')).rows[0]!.n, before);
  } finally {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
});
