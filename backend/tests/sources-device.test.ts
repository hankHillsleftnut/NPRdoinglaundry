import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test, { before, after } from 'node:test';
import { brainKey, DeviceBatchIn } from '../src/sources/batch.js';
import { supabaseSourceStore, type SourceDbClient, type SourceFilter } from '../src/sources/store.js';
import { freshDatabase, insertUser, type PGlite } from './support/database.js';
import { AGENT_INTEGRATION_TABLES_SQL } from './support/agent-tables.js';
import { startHarness, type AgentRoutes, type Harness } from './support/harness.js';
import { doorSuite } from './support/door-suite.js';

const fixtures = join(__dirname, '../../docs/team/contracts/fixtures/06');
const read = (name: string) => JSON.parse(readFileSync(join(fixtures, name), 'utf8'));
const batchBody = read('source.batch.request.json');
const batchResponse = read('source.batch.response.json');
const connectedResponse = read('source.connected.response.json');
const BRAIN = 'POST /integrations/enqueue-device-batch';
const KEY = 'batch-key-0001';
const SENTINEL = 'SENTINEL-SLEEP-7h';

/** The store's PostgREST subset on real SQL, for the three tables the batch and connected doors touch. */
function sourceDb(db: PGlite): SourceDbClient {
  return { from(table) { return {
    async upsert(row, options) {
      if (table !== 'integration_connections' || options.onConflict !== 'user_id,provider_id') return { data: null, error: { code: 'unexpected' } };
      await db.query(
        `INSERT INTO integration_connections(user_id,provider_id,collection_mode,status,connected_at,last_verified_at,disconnected_at) VALUES ($1,$2,$3,$4,$5,$6,$7)
         ON CONFLICT (user_id,provider_id) DO UPDATE SET collection_mode=EXCLUDED.collection_mode,status=EXCLUDED.status,connected_at=EXCLUDED.connected_at,last_verified_at=EXCLUDED.last_verified_at,disconnected_at=EXCLUDED.disconnected_at`,
        [row.user_id, row.provider_id, row.collection_mode, row.status, row.connected_at, row.last_verified_at, row.disconnected_at]);
      return { data: null, error: null };
    },
    select(columns) {
      const clauses: string[] = [];
      const params: unknown[] = [];
      let active: string[] = [];
      let cap: number | null = null;
      const bind = (value: unknown) => { params.push(value); return `$${params.length}`; };
      const execute = async () => {
        let sql: string;
        if (table === 'integration_connections' && columns === 'id') sql = 'SELECT t.id FROM integration_connections t';
        else if (table === 'integration_connections') {
          const statuses = bind(active);
          sql = `SELECT t.id,t.provider_id,t.status,t.disconnected_at,
            (SELECT json_build_object('last_attempt_at',s.last_attempt_at,'last_success_at',s.last_success_at,'last_error',s.last_error,'consecutive_failures',s.consecutive_failures) FROM integration_sync_states s WHERE s.connection_id=t.id) AS integration_sync_states,
            COALESCE((SELECT json_agg(json_build_object('status',j.status,'created_at',j.created_at,'updated_at',j.updated_at)) FROM integration_jobs j WHERE j.connection_id=t.id AND j.status=ANY(${statuses}::text[])), '[]') AS integration_jobs FROM integration_connections t`;
        } else if (table === 'source_items') sql = 'SELECT t.id FROM source_items t';
        else if (table === 'integration_jobs') sql = 'SELECT t.id FROM integration_jobs t';
        else throw new Error(`unexpected table ${table}`);
        sql += clauses.length ? ` WHERE ${clauses.join(' AND ')}` : '';
        if (cap !== null) sql += ` LIMIT ${cap}`;
        return { data: (await db.query(sql, params)).rows, error: null };
      };
      const query: SourceFilter = {
        eq(column, value) { clauses.push(`t.${column}=${bind(value)}`); return query; },
        in(column, values) { if (column === 'integration_jobs.status') active = values; else clauses.push(`t.${column}=ANY(${bind(values)}::uuid[])`); return query; },
        limit(count) { cap = count; return query; },
        is(column) { clauses.push(`t.${column} IS NULL`); return query; },
        then(ok, fail) { return execute().then(ok, fail); },
      };
      return query;
    },
  }; } };
}

let db: PGlite;
before(async () => {
  db = await freshDatabase();
  await db.exec(AGENT_INTEGRATION_TABLES_SQL);
  // Brain migration 108 (not modelled by the shared tables): the job key the replay check reads.
  await db.exec('ALTER TABLE integration_jobs ADD COLUMN IF NOT EXISTS idempotency_key TEXT');
});
after(async () => { await db?.close(); });
const store = () => supabaseSourceStore(sourceDb(db));

const connectionRows = async (userId: string) => (await db.query<{ status: string; collection_mode: string }>('SELECT status,collection_mode FROM integration_connections WHERE user_id=$1', [userId])).rows;

/** The brain's behaviour that matters here: ensureConnection, then one job per (connection, key). */
function fakeBrain(reply: { status: number; body?: unknown } = { status: 202, body: { jobId: 'job-1', status: 'queued' } }): AgentRoutes {
  return { [BRAIN]: async (body) => {
    const b = body as { userId: string; providerId: string; idempotencyKey: string };
    if (reply.status === 202) {
      await db.query("INSERT INTO integration_connections(user_id,provider_id,collection_mode) VALUES ($1,$2,'native_ios') ON CONFLICT (user_id,provider_id) DO NOTHING", [b.userId, b.providerId]);
      const { rows } = await db.query<{ id: string }>('SELECT id FROM integration_connections WHERE user_id=$1 AND provider_id=$2', [b.userId, b.providerId]);
      const existing = await db.query('SELECT 1 FROM integration_jobs WHERE connection_id=$1 AND idempotency_key=$2', [rows[0]!.id, b.idempotencyKey]);
      if (!existing.rows.length) await db.query("INSERT INTO integration_jobs(connection_id,job_type,status,idempotency_key) VALUES ($1,'incremental_sync','queued',$2)", [rows[0]!.id, b.idempotencyKey]);
    }
    return reply;
  } };
}

/** The scene the fixture row describes: connected, read on 21 Oct, with data. */
async function seedHealth(userId: string) {
  await db.query('INSERT INTO users(id,apple_user_id) VALUES ($1,$2) ON CONFLICT DO NOTHING', [userId, `device-suite-${userId}`]);
  await db.query('DELETE FROM integration_connections WHERE user_id=$1', [userId]);
  await store().markConnected(userId, 'healthkit', '2026-10-20T00:00:00.000Z');
  const { rows } = await db.query<{ id: string }>("SELECT id FROM integration_connections WHERE user_id=$1 AND provider_id='healthkit'", [userId]);
  await db.query('INSERT INTO integration_sync_states(connection_id,last_success_at,last_attempt_at) VALUES ($1,$2,$2)', [rows[0]!.id, '2026-10-21T06:10:00.000Z']);
  await db.query("INSERT INTO source_items(user_id,connection_id,provider_object_type,provider_object_id,canonical_type,normalizer_version) VALUES ($1,$2,'test','test','test','test')", [userId, rows[0]!.id]);
  return rows[0]!.id;
}

const auth = (h: Harness, user: string) => ({ Authorization: `Bearer ${h.asUser(user)}` });
const send = (h: Harness, user: string, id: string, body: unknown, key: string | null = KEY) =>
  h.request('POST', `/v2/sources/${id}/batches`, body, { ...auth(h, user), ...(key === null ? {} : { 'Idempotency-Key': key }) });
const withBrain = async (routes: AgentRoutes, fn: (h: Harness, user: string) => Promise<void>) => {
  const user = await insertUser(db);
  const h = await startHarness({ sources: store(), agentRoutes: routes });
  try { await fn(h, user); } finally { await h.close(); }
};

test('(a) connected, then a batch: the brain gets exactly the batch for the caller, the answer is the fixture', () => withBrain(fakeBrain(), async (h, user) => {
  const connected = await h.request('POST', '/v2/sources/healthkit/connected', { granted: true }, auth(h, user));
  assert.equal(connected.status, 200);
  const id = await seedHealth(user); // reads as connected with data, as the fixture row does
  assert.ok(id);
  const res = await send(h, user, 'healthkit', batchBody);
  assert.equal(res.status, 202);
  assert.deepEqual(res.body, batchResponse);
  assert.equal(h.agentCalls.length, 1);
  const { idempotencyKey, ...sent } = h.agentCalls[0]!.body as Record<string, unknown>;
  assert.deepEqual(sent, { userId: user, providerId: 'healthkit', collectionMode: 'native_ios', runType: batchBody.runType, cursorBefore: batchBody.cursorBefore, cursorAfter: batchBody.cursorAfter, items: batchBody.items });
  assert.match(String(idempotencyKey), new RegExp(`^v2:${KEY}:[0-9a-f]{16}$`));
  assert.equal(idempotencyKey, brainKey(KEY, DeviceBatchIn.parse(batchBody)));
  const log = JSON.parse(h.logLines.at(-1)!);
  assert.equal(log.events, 1);
  assert.equal(log.syncing, 1);
}));

test('(b) cross-person: a userId, providerId or key in the body is refused and the brain only ever sees the caller', () => withBrain(fakeBrain(), async (h, user) => {
  for (const extra of [{ userId: '22222222-2222-4222-8222-222222222222' }, { providerId: 'google_calendar' }, { idempotencyKey: 'v2:mine:0000000000000000' }]) {
    const res = await send(h, user, 'healthkit', { ...batchBody, ...extra });
    assert.equal(res.status, 400);
    assert.equal((res.body as { error: { code: string } }).error.code, 'invalid_request');
  }
  assert.equal(h.agentCalls.length, 0);
  assert.equal((await send(h, user, 'healthkit', batchBody)).status, 202);
  for (const call of h.agentCalls) assert.equal((call.body as { userId: string }).userId, user);
}));

test('(c) replay: same key and body is the same job answered 200; a changed body under the same key is a new job', () => withBrain(fakeBrain(), async (h, user) => {
  const first = await send(h, user, 'healthkit', batchBody);
  const second = await send(h, user, 'healthkit', batchBody);
  assert.equal(first.status, 202);
  assert.equal(second.status, 200);
  assert.deepEqual((second.body as { data: unknown }).data, (first.body as { data: unknown }).data);
  assert.equal(h.agentCalls.length, 2, 'the door always asks; the brain dedupes');
  const keys = h.agentCalls.map((c) => (c.body as { idempotencyKey: string }).idempotencyKey);
  assert.equal(keys[0], keys[1]);
  const changed = { ...batchBody, items: [{ ...batchBody.items[0], payload: { day: '2026-10-21', steps: 9100 } }] };
  const third = await send(h, user, 'healthkit', changed);
  assert.equal(third.status, 202, 'a changed batch is a new job, never a silent drop');
  const key3 = (h.agentCalls[2]!.body as { idempotencyKey: string }).idempotencyKey;
  assert.notEqual(key3, keys[0]);
  assert.equal(key3.slice(0, -16), keys[0]!.slice(0, -16));
  assert.equal((await db.query('SELECT 1 FROM integration_jobs j JOIN integration_connections c ON c.id=j.connection_id WHERE c.user_id=$1', [user])).rows.length, 2);
}));

test('(d) only an offered on-phone source takes a batch; bad bodies and keys are invalid_request; nothing is touched', () => withBrain(fakeBrain(), async (h, user) => {
  for (const id of ['screen_time', 'google_calendar', 'chatgpt', 'nope']) {
    const res = await send(h, user, id, batchBody);
    assert.equal(res.status, 404, id);
    assert.equal((res.body as { error: { code: string } }).error.code, 'not_found');
    const connected = await h.request('POST', `/v2/sources/${id}/connected`, { granted: true }, auth(h, user));
    assert.equal(connected.status, 404, id);
  }
  assert.equal(h.agentCalls.length, 0);
  assert.equal((await connectionRows(user)).length, 0, 'the store is untouched');
  const code = (res: { body: unknown }) => (res.body as { error: { code: string } }).error.code;
  const bad = [
    await send(h, user, 'healthkit', { ...batchBody, items: [] }),
    await send(h, user, 'healthkit', { ...batchBody, items: Array(101).fill(batchBody.items[0]) }),
    await send(h, user, 'healthkit', batchBody, null),
    await send(h, user, 'healthkit', batchBody, 'short'),
    await send(h, user, 'healthkit', batchBody, 'k'.repeat(201)),
  ];
  for (const res of bad) { assert.equal(res.status, 400); assert.equal(code(res), 'invalid_request'); }
  assert.equal(h.agentCalls.length, 0);
}));

test('(e) no content leaks: the sentinel and the key reach no log line or response, on a brain 400 or 500', async () => {
  const secretKey = 'secret-key-SENTINEL-KEY';
  const leaky = { ...batchBody, items: [{ ...batchBody.items[0], canonicalText: SENTINEL }] };
  for (const reply of [
    { status: 400, body: { error: 'invalid integration batch', details: [{ message: SENTINEL, path: ['items', 0, 'canonicalText'] }] } },
    { status: 500, body: { error: `relation failed near ${SENTINEL}` } },
  ]) {
    await withBrain(fakeBrain(reply), async (h, user) => {
      const res = await send(h, user, 'healthkit', leaky, secretKey);
      assert.ok(res.status >= 400);
      const seen = JSON.stringify([res.body, h.logLines]);
      assert.equal(seen.includes(SENTINEL), false);
      assert.equal(seen.includes(secretKey), false);
      assert.equal(seen.includes('details'), false);
    });
  }
  await withBrain(fakeBrain(), async (h, user) => {
    const res = await send(h, user, 'healthkit', leaky, secretKey);
    assert.equal(res.status, 202);
    assert.equal(JSON.stringify([res.body, h.logLines]).includes(SENTINEL), false);
    assert.equal(JSON.stringify([res.body, h.logLines]).includes(secretKey), false);
    assert.deepEqual(Object.keys(JSON.parse(h.logLines.at(-1)!)).sort(), ['door', 'events', 'ms', 'status', 'syncing', 'userId'].sort().filter((k) => k in JSON.parse(h.logLines.at(-1)!)));
  });
});

test('(f) connected: one connected native_ios row, idempotent, granted must be true, a waiting row becomes connected', async () => {
  const user = await insertUser(db);
  const h = await startHarness({ sources: store() });
  try {
    const post = (body: unknown) => h.request('POST', '/v2/sources/healthkit/connected', body, auth(h, user));
    const first = await post({ granted: true });
    assert.equal(first.status, 200);
    assert.deepEqual((first.body as { data: unknown }).data, connectedResponse.data);
    assert.deepEqual(await connectionRows(user), [{ status: 'connected', collection_mode: 'native_ios' }]);
    const again = await post({ granted: true });
    assert.deepEqual(again.body, first.body);
    assert.equal((await connectionRows(user)).length, 1);
    for (const body of [{ granted: false }, {}, { granted: true, userId: user }]) {
      const res = await post(body);
      assert.equal(res.status, 400);
      assert.equal((res.body as { error: { code: string } }).error.code, 'invalid_request');
    }
    // The legacy native-connected wrote action_required; the v2 door must lift it.
    await db.query("UPDATE integration_connections SET status='action_required', disconnected_at=now() WHERE user_id=$1", [user]);
    const lifted = await post({ granted: true });
    assert.equal((lifted.body as { data: { source: { status: string } } }).data.source.status, 'connected');
    assert.deepEqual(await connectionRows(user), [{ status: 'connected', collection_mode: 'native_ios' }]);
    assert.equal(JSON.parse(h.logLines.at(-1)!).connected, 1);
    assert.equal(h.agentCalls.length, 0);
  } finally { await h.close(); }
});

const OK = { route: BRAIN, ok: () => ({ status: 202, body: { jobId: 'job-1', status: 'queued' } }) };

doorSuite({
  method: 'POST', path: '/v2/sources/healthkit/batches', bucket: 'write', validBody: batchBody, invalid: { body: { ...batchBody, items: [] } },
  agent: OK, headers: { 'Idempotency-Key': KEY }, stores: () => ({ sources: store() }),
  // Another person's id is the same path: the id is a catalogue constant and ownership is the caller, so the suite's 404 case does not apply (test (b) holds the cross-person claim).
  pathFor: () => '/v2/sources/healthkit/batches',
  // A job already under the brain's key makes the suite's one request a replay: 200.
  setup: async (_h, user) => {
    const connection = await seedHealth(user);
    await db.query("INSERT INTO integration_jobs(connection_id,job_type,status,idempotency_key) VALUES ($1,'incremental_sync','queued',$2)", [connection, brainKey(KEY, DeviceBatchIn.parse(batchBody))]);
  },
  expect: () => batchResponse.data,
});

doorSuite({
  method: 'POST', path: '/v2/sources/healthkit/connected', bucket: 'write', validBody: { granted: true }, invalid: { body: { granted: false } },
  stores: () => ({ sources: store() }), pathFor: () => '/v2/sources/healthkit/connected',
  setup: async (_h, user) => {
    await db.query('INSERT INTO users(id,apple_user_id) VALUES ($1,$2) ON CONFLICT DO NOTHING', [user, `device-suite-${user}`]);
    await db.query('DELETE FROM integration_connections WHERE user_id=$1', [user]);
  },
  expect: () => connectedResponse.data,
});
