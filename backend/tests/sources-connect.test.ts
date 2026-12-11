import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test, { before, after } from 'node:test';
import { config } from '../src/utils/config.js';
import { freshDatabase, insertUser, type PGlite } from './support/database.js';
import { AGENT_INTEGRATION_TABLES_SQL } from './support/agent-tables.js';
import { supabaseOAuthStateStore, type OAuthStateRow } from '../src/sources/oauth-state-store.js';
import { DOOR_LOG_FIELDS } from '../src/utils/log.js';
import type { Request, Response, RequestHandler, Router } from 'express';
import { createDoorKit } from '../src/doors/door.js';
import { DOOR_LIMITS, MemoryLimiter } from '../src/doors/limits.js';
import type { AgentDoorClient } from '../src/doors/agent.js';

// Providers snapshot config at module load; use invented credentials before loading the app.
Object.assign(config.integrations, {
  googleClientId: 'test-google-client', googleClientSecret: 'test-google-secret',
  spotifyClientId: 'test-spotify-client', spotifyClientSecret: 'test-spotify-secret',
  redditClientId: 'test-reddit-client', redditClientSecret: 'test-reddit-secret',
  tiktokClientKey: 'test-tiktok-key', tiktokClientSecret: 'test-tiktok-secret',
  linkedinClientId: 'test-linkedin-client', linkedinClientSecret: 'test-linkedin-secret',
  xClientId: 'test-x-client', xClientSecret: 'test-x-secret',
});
const { startHarness } = require('./support/harness.js') as typeof import('./support/harness.js');
const { doorSuite } = require('./support/door-suite.js') as typeof import('./support/door-suite.js');
const { SourceConnectResponse, connectSource } = require('../src/sources/connect.js') as typeof import('../src/sources/connect.js');
const { mountSourceDoors } = require('../src/sources/doors.js') as typeof import('../src/sources/doors.js');
const fixture = JSON.parse(readFileSync(join(__dirname, '../../docs/team/contracts/fixtures/06/source.connect.response.json'), 'utf8'));
const hash = (value: string) => createHash('sha256').update(value).digest('hex');
const NOW = 1_800_000_000_000;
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
after(async () => { await db?.close(); });

function store() {
  return supabaseOAuthStateStore({ from(table) {
    assert.equal(table, 'integration_oauth_states');
    return { async insert(row) {
      await db.query(`INSERT INTO integration_oauth_states
        (user_id,provider_id,state_hash,code_verifier,redirect_uri,expires_at) VALUES ($1,$2,$3,$4,$5,$6)`,
      [row.user_id, row.provider_id, row.state_hash, row.code_verifier, row.redirect_uri, row.expires_at]);
      return { error: null };
    } };
  } });
}
const sources = {
  connections: async () => { throw new Error('connect must not read or change connections'); },
  markConnected: async () => { throw new Error('connect must not mark connections'); },
  jobByKey: async () => { throw new Error('connect must not read jobs'); },
};
const rows = async (user: string) => (await db.query<OAuthStateRow & { consumed_at: null }>(
  'SELECT * FROM integration_oauth_states WHERE user_id=$1', [user])).rows;

async function checkStart(data: unknown, user: string, id: string, now: number) {
  const response = SourceConnectResponse.parse(data);
  const url = new URL(response.authorizationUrl);
  assert.equal(url.hostname, 'accounts.google.com');
  assert.equal(url.searchParams.get('client_id'), 'test-google-client');
  assert.equal(url.searchParams.get('code_challenge_method'), 'S256');
  assert.equal(url.searchParams.get('response_type'), 'code');
  const state = url.searchParams.get('state')!;
  assert.ok(state);
  const saved = (await rows(user)).find((row) => row.state_hash === hash(state))!;
  assert.ok(saved);
  assert.equal(saved.provider_id, id);
  assert.equal(saved.user_id, user);
  assert.equal(saved.consumed_at, null);
  assert.equal(new Date(saved.expires_at).getTime(), now + 10 * 60_000);
  assert.ok(saved.redirect_uri.endsWith(`/integrations/${id}/connect/callback`));
  assert.equal(url.searchParams.get('redirect_uri'), saved.redirect_uri);
  assert.equal(url.searchParams.get('code_challenge'), createHash('sha256').update(saved.code_verifier).digest('base64url'));
  assert.equal(Buffer.from(state, 'base64url').length, 32);
  assert.equal(Buffer.from(saved.code_verifier, 'base64url').length, 64);
  return { url: response.authorizationUrl, state, verifier: saved.code_verifier };
}

for (const id of ['google_calendar', 'google_docs']) {
  test(`${id}: HTTP start stores PKCE for the caller and logs no OAuth values`, async () => {
    const user = await insertUser(db);
    const h = await startHarness({ sources, oauthStates: store() });
    try {
      const res = await h.request('POST', `/v2/sources/${id}/connect`, {}, { Authorization: `Bearer ${h.asUser(user)}` });
      assert.equal(res.status, 200);
      const privateValues = await checkStart((res.body as { data: unknown }).data, user, id, h.clock.now);
      assert.equal((await rows(user)).length, 1);
      const line = JSON.parse(h.logLines.at(-1)!);
      assert.equal(line.door, 'sources.connect');
      assert.equal(line.status, 200);
      for (const field of Object.keys(line)) assert.ok((DOOR_LOG_FIELDS as readonly string[]).includes(field));
      for (const value of Object.values(privateValues)) assert.ok(h.logLines.every((log) => !log.includes(value)));
      assert.equal(h.agentCalls.length, 0);
    } finally { await h.close(); }
  });
}

test('HTTP unoffered ids, nonempty body and missing authentication are refused', async () => {
  const user = await insertUser(db);
  const h = await startHarness({ sources, oauthStates: store() });
  const auth = { Authorization: `Bearer ${h.asUser(user)}` };
  try {
    for (const id of ['gmail', 'youtube', 'spotify', 'healthkit', 'chatgpt', 'nope']) {
      const res = await h.request('POST', `/v2/sources/${id}/connect`, {}, auth);
      assert.equal(res.status, 404);
      assert.equal((res.body as { error: { code: string } }).error.code, 'not_found');
    }
    const invalid = await h.request('POST', '/v2/sources/google_docs/connect', { userId: user }, auth);
    assert.equal(invalid.status, 400);
    assert.equal((invalid.body as { error: { code: string } }).error.code, 'invalid_request');
    const anonymous = await h.request('POST', '/v2/sources/google_docs/connect', {});
    assert.equal(anonymous.status, 401);
    assert.equal((anonymous.body as { error: { code: string } }).error.code, 'unauthenticated');
    assert.equal((await rows(user)).length, 0);
  } finally { await h.close(); }
});

test('HTTP reconnect makes two fresh states and leaves the connected row unchanged', async () => {
  const user = await insertUser(db);
  await db.query("INSERT INTO integration_connections(user_id,provider_id,collection_mode,status) VALUES ($1,'google_calendar','oauth_api','connected')", [user]);
  const connections = () => db.query('SELECT * FROM integration_connections WHERE user_id=$1', [user]);
  const before = (await connections()).rows;
  const h = await startHarness({ sources, oauthStates: store() });
  try {
    const starts = [];
    for (let i = 0; i < 2; i++) {
      const res = await h.request('POST', '/v2/sources/google_calendar/connect', {}, { Authorization: `Bearer ${h.asUser(user)}` });
      assert.equal(res.status, 200);
      starts.push(await checkStart((res.body as { data: unknown }).data, user, 'google_calendar', h.clock.now));
    }
    assert.notEqual(starts[0]!.state, starts[1]!.state);
    assert.notEqual(starts[0]!.verifier, starts[1]!.verifier);
    assert.equal((await rows(user)).length, 2);
    assert.deepEqual((await connections()).rows, before);
  } finally { await h.close(); }
});

test('direct: fixture decodes and app return link defaults to the existing scheme', () => {
  assert.deepEqual(SourceConnectResponse.parse(fixture.data), fixture.data);
  assert.equal(config.integrations.appRedirectUrl, 'retrospect://integration-connected');
});
test('direct: offered sources persist real PKCE states without sockets', async () => {
  const user = await insertUser(db);
  for (const id of ['google_calendar', 'google_docs']) {
    await checkStart(await connectSource(id, user, NOW, store()), user, id, NOW);
  }
  assert.equal((await rows(user)).length, 2);
});
test('direct: closed list, absent store and failed persistence fail safely', async () => {
  const user = await insertUser(db);
  for (const id of ['gmail', 'youtube', 'spotify', 'healthkit', 'chatgpt', 'nope', 'google']) {
    await assert.rejects(connectSource(id, user, NOW, store()), { code: 'not_found' });
  }
  await assert.rejects(connectSource('google_docs', user, NOW), { code: 'internal' });
  const failed = supabaseOAuthStateStore({ from: () => ({ insert: async () => ({ error: { message: 'PRIVATE_DB_ERROR' } }) }) });
  await assert.rejects(connectSource('google_docs', user, NOW, failed), { message: 'OAuth state save failed' });
  const rejected = supabaseOAuthStateStore({ from: () => ({ insert: async () => { throw new Error('PRIVATE_DB_ERROR'); } }) });
  await assert.rejects(connectSource('google_docs', user, NOW, rejected), { message: 'OAuth state save failed' });
  assert.equal((await rows(user)).length, 0);
});

test('direct: mounted door enforces empty bodies, auth, logs and write limits', async () => {
  const user = await insertUser(db);
  const logs: Record<string, unknown>[] = [];
  let handler: RequestHandler;
  const door = createDoorKit({
    agent: {} as AgentDoorClient, limiter: new MemoryLimiter(), now: () => NOW,
    versions: { minVersion: '1.0 (1)', requireVersion: false },
    log: { door: (line) => { logs.push({ ...line }); } },
    reportBug: () => assert.fail('unexpected door bug'),
  });
  mountSourceDoors({ post: (path: string, fn: RequestHandler) => {
    if (path === '/sources/:id/connect') handler = fn;
  }, get: () => {} } as unknown as Router,
    door, { sources, oauthStates: store(), onboarding: {
      latestAnswers: async () => { throw new Error('connect must not read onboarding'); },
    } });
  const send = (body: unknown, authenticated = true) => new Promise<{ status: number; body: { data: unknown; error: { code: string } } }>((resolve) => {
    const req = { method: 'POST', params: { id: 'google_calendar' }, body,
      user: authenticated ? { id: user } : undefined, header: () => undefined } as unknown as Request;
    let status = 200;
    const res = { status(code: number) { status = code; return res; },
      setHeader: () => {}, json(body: { data: unknown; error: { code: string } }) { resolve({ status, body }); } } as unknown as Response;
    handler(req, res, () => assert.fail('must not fall through'));
  });
  for (const body of [{ userId: user }, { id: 'google_calendar' }, ['unexpected'], 'unexpected']) {
    const invalid = await send(body);
    assert.equal(invalid.status, 400);
    assert.equal(invalid.body.error.code, 'invalid_request');
  }
  assert.equal((await send({}, false)).body.error.code, 'unauthenticated');
  const started = await send({});
  assert.equal(started.status, 200);
  const privateValues = await checkStart(started.body.data, user, 'google_calendar', NOW);
  for (const line of logs) for (const field of Object.keys(line)) assert.ok((DOOR_LOG_FIELDS as readonly string[]).includes(field));
  for (const value of Object.values(privateValues)) assert.ok(!JSON.stringify(logs).includes(value));
  // Four invalid requests and one success already took the caller's write bucket.
  const max = Math.min(...DOOR_LIMITS.buckets.write.map((window) => window.max));
  for (let i = 5; i < max; i++) assert.equal((await send({})).status, 200);
  const limited = await send({});
  assert.equal(limited.status, 429);
  assert.equal(limited.body.error.code, 'rate_limited');
});

// BE.sources.oauth: the extra account sources are OFF until their SOURCE_CONNECT_* name is `true`.
const FLAGS = ['SOURCE_CONNECT_SPOTIFY', 'SOURCE_CONNECT_REDDIT', 'SOURCE_CONNECT_YOUTUBE', 'SOURCE_CONNECT_TIKTOK',
  'SOURCE_CONNECT_X', 'SOURCE_CONNECT_LINKEDIN', 'SOURCE_CONNECT_GMAIL'];
async function withFlags<T>(on: string[], run: () => Promise<T>): Promise<T> {
  const saved = FLAGS.map((name) => [name, process.env[name]] as const);
  for (const name of FLAGS) delete process.env[name];
  for (const name of on) process.env[name] = 'true';
  try { return await run(); } finally {
    for (const [name, value] of saved) { if (value === undefined) delete process.env[name]; else process.env[name] = value; }
  }
}
const SECRETS = /test-(google|spotify|reddit|tiktok|linkedin|x)-(client|secret|key)/;

test('oauth switch: every flag unset keeps all extra sources not_found and saves nothing', async () => {
  const user = await insertUser(db);
  await withFlags([], async () => {
    for (const id of ['spotify', 'reddit', 'youtube', 'tiktok', 'x', 'linkedin', 'gmail']) {
      await assert.rejects(connectSource(id, user, NOW, store()), { code: 'not_found' });
    }
  });
  assert.equal((await rows(user)).length, 0);
});

test('oauth switch: spotify on with credentials starts the browser flow with its own scopes', async () => {
  const user = await insertUser(db);
  await withFlags(['SOURCE_CONNECT_SPOTIFY'], async () => {
    const h = await startHarness({ sources, oauthStates: store() });
    try {
      const res = await h.request('POST', '/v2/sources/spotify/connect', {}, { Authorization: `Bearer ${h.asUser(user)}` });
      assert.equal(res.status, 200);
      const data = SourceConnectResponse.parse((res.body as { data: unknown }).data);
      assert.equal(data.mode, 'browser');
      const url = new URL(data.authorizationUrl);
      assert.equal(url.hostname, 'accounts.spotify.com');
      const { getOAuthProvider } = require('../src/services/oauth-providers.js') as typeof import('../src/services/oauth-providers.js');
      assert.equal(url.searchParams.get('scope'), getOAuthProvider('spotify').scopes.join(' '));
      const saved = await rows(user);
      assert.equal(saved.length, 1);
      assert.equal(saved[0]!.provider_id, 'spotify');
      assert.ok(h.logLines.every((line) => !SECRETS.test(line) && !line.includes(url.searchParams.get('state')!)));
    } finally { await h.close(); }
  });
});

test('oauth switch: each provider is sent to its own host; TikTok uses client_key', async () => {
  const user = await insertUser(db);
  const hosts: Record<string, string[]> = {
    reddit: ['www.reddit.com'], tiktok: ['www.tiktok.com'], x: ['twitter.com', 'x.com', 'api.x.com'],
    linkedin: ['www.linkedin.com'], youtube: ['accounts.google.com'],
  };
  await withFlags(Object.keys(hosts).map((id) => `SOURCE_CONNECT_${id.toUpperCase()}`), async () => {
    for (const [id, allowed] of Object.entries(hosts)) {
      const url = new URL(SourceConnectResponse.parse(await connectSource(id, user, NOW, store())).authorizationUrl);
      assert.ok(allowed.includes(url.hostname), `${id} host`);
      if (id === 'tiktok') {
        assert.ok(url.searchParams.get('client_key'));
        assert.equal(url.searchParams.get('client_id'), null);
      } else assert.ok(url.searchParams.get('client_id'));
    }
  });
});

test('oauth switch: healthkit, chatgpt and nope stay not_found with every flag on', async () => {
  const user = await insertUser(db);
  await withFlags(FLAGS, async () => {
    for (const id of ['healthkit', 'chatgpt', 'nope', 'pinterest', '__proto__', 'constructor']) {
      await assert.rejects(connectSource(id, user, NOW, store()), { code: 'not_found' });
    }
  });
});

test('oauth switch: GET /v2/sources shows spotify notConnected when on, comingSoon when off', async () => {
  const user = await insertUser(db);
  const statusOf = async (on: string[]) => withFlags(on, async () => {
    const h = await startHarness({ sources: { connections: async () => [], markConnected: async () => {}, jobByKey: async () => false }, oauthStates: store() });
    try {
      const res = await h.request('GET', '/v2/sources', undefined, { Authorization: `Bearer ${h.asUser(user)}` });
      assert.equal(res.status, 200);
      const list = (res.body as { data: { sources: { id: string; status: string }[] } }).data.sources;
      assert.ok(h.logLines.every((line) => !SECRETS.test(line)));
      return list.find((source) => source.id === 'spotify')!.status;
    } finally { await h.close(); }
  });
  assert.equal(await statusOf([]), 'comingSoon');
  assert.equal(await statusOf(['SOURCE_CONNECT_SPOTIFY']), 'notConnected');
});

test('oauth switch: SOURCE_CONNECT_GMAIL_USERS offers Gmail to the listed user only', async () => {
  const listed = await insertUser(db);
  const other = await insertUser(db);
  const saved = process.env.SOURCE_CONNECT_GMAIL_USERS;
  process.env.SOURCE_CONNECT_GMAIL_USERS = ` someone-else , ${listed} `;
  try {
    await withFlags([], async () => {
      const url = new URL(SourceConnectResponse.parse(await connectSource('gmail', listed, NOW, store())).authorizationUrl);
      assert.equal(url.hostname, 'accounts.google.com');
      assert.ok(url.searchParams.get('scope')!.includes('gmail.readonly'));
      await assert.rejects(connectSource('gmail', other, NOW, store()), { code: 'not_found' });
      // The list names Gmail only: other sources stay off for the listed user.
      await assert.rejects(connectSource('spotify', listed, NOW, store()), { code: 'not_found' });
    });
  } finally {
    if (saved === undefined) delete process.env.SOURCE_CONNECT_GMAIL_USERS; else process.env.SOURCE_CONNECT_GMAIL_USERS = saved;
  }
});

test('oauth switch: the Google consent screen asks for Gmail only when the Gmail switch covers the user', async () => {
  const listed = await insertUser(db);
  const other = await insertUser(db);
  const saved = process.env.SOURCE_CONNECT_GMAIL_USERS;
  process.env.SOURCE_CONNECT_GMAIL_USERS = listed.toUpperCase();
  const scopeOf = async (user: string) => new URL(SourceConnectResponse.parse(await connectSource('google_calendar', user, NOW, store())).authorizationUrl).searchParams.get('scope')!;
  try {
    await withFlags([], async () => {
      const unlisted = await scopeOf(other);
      assert.ok(!unlisted.includes('gmail'), 'no Gmail permission for an unlisted user');
      for (const kept of ['calendar.readonly', 'drive.readonly', 'documents.readonly', 'youtube.readonly', 'openid', 'email']) assert.ok(unlisted.includes(kept), kept);
      assert.ok((await scopeOf(listed)).includes('gmail.readonly'), 'listed user (any case) is asked for Gmail');
    });
    await withFlags(['SOURCE_CONNECT_GMAIL'], async () => {
      assert.ok((await scopeOf(other)).includes('gmail.readonly'), 'switch on for everyone');
    });
  } finally {
    if (saved === undefined) delete process.env.SOURCE_CONNECT_GMAIL_USERS; else process.env.SOURCE_CONNECT_GMAIL_USERS = saved;
  }
});

test('oauth switch: GET /v2/sources shows Gmail notConnected to the listed user, comingSoon to another', async () => {
  const listed = await insertUser(db);
  const other = await insertUser(db);
  const saved = process.env.SOURCE_CONNECT_GMAIL_USERS;
  process.env.SOURCE_CONNECT_GMAIL_USERS = listed;
  try {
    await withFlags([], async () => {
      const h = await startHarness({ sources: { connections: async () => [], markConnected: async () => {}, jobByKey: async () => false }, oauthStates: store() });
      try {
        const gmailFor = async (user: string) => {
          const res = await h.request('GET', '/v2/sources', undefined, { Authorization: `Bearer ${h.asUser(user)}` });
          assert.equal(res.status, 200);
          return (res.body as { data: { sources: { id: string; status: string }[] } }).data.sources.find((source) => source.id === 'gmail')!.status;
        };
        assert.equal(await gmailFor(listed), 'notConnected');
        assert.equal(await gmailFor(other), 'comingSoon');
      } finally { await h.close(); }
    });
  } finally {
    if (saved === undefined) delete process.env.SOURCE_CONNECT_GMAIL_USERS; else process.env.SOURCE_CONNECT_GMAIL_USERS = saved;
  }
});

test('listedFor: exact ids from a trimmed comma list; no user or no list is never listed', () => {
  const { listedFor } = require('../src/sources/connect.js') as typeof import('../src/sources/connect.js');
  const env = { SOURCE_CONNECT_GMAIL_USERS: 'a-1, b-2 ,,' };
  assert.equal(listedFor('SOURCE_CONNECT_GMAIL', 'a-1', env), true);
  assert.equal(listedFor('SOURCE_CONNECT_GMAIL', 'b-2', env), true);
  assert.equal(listedFor('SOURCE_CONNECT_GMAIL', 'a', env), false);
  assert.equal(listedFor('SOURCE_CONNECT_GMAIL', undefined, env), false);
  assert.equal(listedFor('SOURCE_CONNECT_GMAIL', 'a-1', {}), false);
  assert.equal(listedFor('SOURCE_CONNECT_SPOTIFY', 'a-1', env), false);
});

doorSuite({
  method: 'POST', path: '/v2/sources/google_calendar/connect', bucket: 'write', validBody: {},
  invalid: { body: { userId: 'other' } },
  stores: () => ({ sources, oauthStates: store() }),
  setup: async (_h, user) => {
    await db.query('INSERT INTO users(id,apple_user_id) VALUES ($1,$2) ON CONFLICT DO NOTHING', [user, `connect-suite-${user}`]);
  },
  expect: (_user, data) => SourceConnectResponse.parse(data),
});
