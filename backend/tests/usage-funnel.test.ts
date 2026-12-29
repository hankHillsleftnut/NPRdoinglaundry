import test from 'node:test';
import assert from 'node:assert/strict';
import express from 'express';
import type { AddressInfo } from 'node:net';
import { asServiceRole, freshDatabase, insertUser, type PGlite } from './support/database.js';
import { AGENT_INTEGRATION_TABLES_SQL } from './support/agent-tables.js';
import { mountAdmin } from '../src/routes/admin-mount.js';
import { supabaseUsageReader, type UsageReader } from '../src/usage/admin.js';

/** Where people stop (migration 051), on a real Postgres. */
const NOW = Date.parse('2026-12-29T12:00:00.000Z');
const HOUR = 3_600_000;
const DAY = 24 * HOUR;
const iso = (ms: number) => new Date(ms).toISOString();

async function person(db: PGlite, joined: number) {
  const id = await insertUser(db);
  await db.query('UPDATE users SET created_at = $2 WHERE id = $1', [id, iso(joined)]);
  const add = (source: string, kind: string, name: string, at: number, props: object) =>
    db.query('INSERT INTO usage_events (user_id, source, kind, name, properties, occurred_at) VALUES ($1,$2,$3,$4,$5,$6)', [id, source, kind, name, JSON.stringify(props), iso(at)]);
  return {
    door: (name: string, at: number, status = 200) => add('server', 'track', name, at, { status }),
    page: (screen: string, at: number) => add('app', 'screen', 'screen_shown', at, { screen }),
  };
}

test('the funnel counts each person once a step, only for doors that answered, and says where quiet people stopped', async () => {
  const db = await freshDatabase();
  const start = NOW - 20 * DAY;
  // Joined before the first event was kept: not counted, or they would look as if they never did the early steps.
  await person(db, start - DAY);

  const all = await person(db, start + HOUR);
  await all.door('invites.redeem', start);
  for (const name of ['onboarding.answers.create', 'onboarding.answers.create', 'sources.connected', 'onboarding.complete', 'entries.create', 'threads.send']) await all.door(name, start + 2 * HOUR);
  await all.door('entries.list', start + 10 * DAY);
  await all.page('journal', NOW - HOUR); // still here: not a stop

  const stopped = await person(db, start + 2 * HOUR);
  await stopped.door('onboarding.answers.create', start + 3 * HOUR);
  await stopped.door('sources.connected', start + 3 * HOUR, 502); // it failed, so they did not connect
  await stopped.page('sign_in', start + 2 * HOUR);
  await stopped.page('first_run', start + 3 * HOUR);

  await person(db, start + 3 * HOUR); // signed up and nothing else

  await asServiceRole(db, async () => {
    const funnel = await db.query<{ step: string; people: number }>('SELECT * FROM usage_funnel($1)', [iso(NOW - 30 * DAY)]);
    assert.deepEqual(funnel.rows.map((r) => [r.step, r.people]), [
      ['joined', 3], ['answered', 2], ['connected', 1], ['finished', 1], ['wrote', 1], ['next_day', 1], ['next_week', 1],
    ]);
    const stops = await db.query<{ screen: string; people: number }>('SELECT * FROM usage_stops($1, $2)', [iso(NOW - 30 * DAY), iso(NOW)]);
    assert.deepEqual(stops.rows.map((r) => [r.screen, r.people]), [['first_run', 1], ['unknown', 1]]);
  });
  await db.close();
});

test('someone who connected Google counts as connected, though that leaves no event', async () => {
  const db = await freshDatabase();
  const joinedAt = NOW - 5 * DAY;
  const first = await person(db, joinedAt - 3 * DAY);
  await first.page('first_run', joinedAt - 3 * DAY); // an old page sent late must not move the start back
  const p = await person(db, joinedAt + HOUR);
  await p.door('onboarding.answers.create', joinedAt);
  await db.exec(AGENT_INTEGRATION_TABLES_SQL);
  await db.query(`INSERT INTO integration_connections (user_id, provider_id, collection_mode) SELECT id, 'google_calendar', 'oauth_api' FROM users`);
  const { rows } = await db.query<{ step: string; people: number }>('SELECT * FROM usage_funnel($1)', [iso(NOW - 30 * DAY)]);
  assert.deepEqual(rows.slice(0, 3).map((r) => [r.step, r.people]), [['joined', 1], ['answered', 1], ['connected', 1]]);
  await db.close();
});

test('with no events yet nothing is counted, and the public key can call neither function', async () => {
  const db = await freshDatabase();
  await insertUser(db);
  const { rows } = await db.query<{ people: number }>('SELECT * FROM usage_funnel($1)', [iso(0)]);
  assert.equal(rows.length, 7);
  for (const role of ['anon', 'authenticated']) {
    for (const fn of ['usage_funnel(timestamptz)', 'usage_stops(timestamptz, timestamptz)']) {
      const r = await db.query<{ ok: boolean }>('SELECT has_function_privilege($1, $2, \'EXECUTE\') AS ok', [role, fn]);
      assert.equal(r.rows[0]?.ok, false, `${role} ${fn}`);
    }
  }
  await db.close();
});

async function get(path: string, reader: UsageReader, secret = 's') {
  const app = express();
  mountAdmin(app, { secret: 's', publicDir: '.', usage: { reader, now: () => NOW } });
  const server = app.listen(0);
  try {
    const res = await fetch(`http://127.0.0.1:${(server.address() as AddressInfo).port}${path}`, { headers: { 'x-admin-secret': secret } });
    return { status: res.status, body: await res.json().catch(() => null) as { data?: { notReady: boolean; steps: unknown[] } } | null };
  } finally {
    server.close();
  }
}

test('the admin door needs the secret, checks days, and says when the migration is not applied', async () => {
  const reader: UsageReader = { funnel: async () => [{ step: 'joined', people: 2 }], stops: async () => [] };
  assert.deepEqual((await get('/admin/usage/funnel?days=7', reader)).body?.data, { days: 7, notReady: false, steps: [{ step: 'joined', people: 2 }], stops: [] });
  assert.equal((await get('/admin/usage/funnel', reader, 'wrong')).status, 403);
  for (const days of ['0', '91', 'x', '1.5']) assert.equal((await get(`/admin/usage/funnel?days=${days}`, reader)).status, 400);

  const failing = (code: string) => supabaseUsageReader({ rpc: async () => ({ data: null, error: { code } }) });
  assert.equal((await get('/admin/usage/funnel', failing('PGRST202'))).body?.data?.notReady, true);
  assert.equal((await get('/admin/usage/funnel', failing('57014'))).status, 500);
});
