import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test, { before, after } from 'node:test';
import { INTEGRATION_CATALOG } from '../src/services/integration-catalog.js';
import { supabaseSourceStore, type SourceDbClient, type SourceFilter } from '../src/sources/store.js';
import { freshDatabase, insertUser, type PGlite } from './support/database.js';
import { AGENT_INTEGRATION_TABLES_SQL } from './support/agent-tables.js';
import { startHarness } from './support/harness.js';
import { doorSuite } from './support/door-suite.js';

const fixture = JSON.parse(readFileSync(join(__dirname, '../../docs/team/contracts/fixtures/06/sources.json'), 'utf8'));
const PRIVATE_ERROR = 'PRIVATE_PROVIDER_ERROR';

/** The store's PostgREST subset on real SQL, including embedded filters; aggregates are refused as in production. */
function sourceDb(db: PGlite): SourceDbClient {
  return { from(table) { return { upsert: () => Promise.reject(new Error('this list test never writes')), select(columns) {
    const clauses: string[] = [];
    const params: unknown[] = [];
    let active: string[] = [];
    let cap: number | null = null;
    const bind = (value: unknown) => { params.push(value); return `$${params.length}`; };
    const ident = (column: string) => { assert.match(column, /^[a-z_]+$/); return `t.${column}`; };
    const execute = async () => {
      assert.ok(['integration_connections', 'source_items'].includes(table));
      let sql: string;
      if (table === 'integration_connections') {
        assert.equal(columns, 'id,provider_id,status,disconnected_at,integration_sync_states(last_attempt_at,last_success_at,last_error,consecutive_failures),integration_jobs(status,created_at,updated_at)');
        const statuses = bind(active);
        sql = `SELECT t.id,t.provider_id,t.status,t.disconnected_at,
          (SELECT json_build_object('last_attempt_at',s.last_attempt_at,'last_success_at',s.last_success_at,'last_error',s.last_error,'consecutive_failures',s.consecutive_failures) FROM integration_sync_states s WHERE s.connection_id=t.id) AS integration_sync_states,
          COALESCE((SELECT json_agg(json_build_object('status',j.status,'created_at',j.created_at,'updated_at',j.updated_at)) FROM integration_jobs j WHERE j.connection_id=t.id AND j.status=ANY(${statuses}::text[])), '[]') AS integration_jobs FROM integration_connections t`;
      } else {
        // Production refuses aggregates (PGRST123 unless db-aggregates-enabled); so does this harness.
        assert.doesNotMatch(columns, /\(/, 'PostgREST aggregates are off in production');
        assert.equal(columns, 'id');
        sql = 'SELECT t.id FROM source_items t';
      }
      sql += clauses.length ? ` WHERE ${clauses.join(' AND ')}` : '';
      if (cap !== null) sql += ` LIMIT ${cap}`;
      const { rows } = await db.query(sql, params);
      return { data: rows, error: null };
    };
    const query: SourceFilter = {
      eq(column, value) { clauses.push(`${ident(column)}=${bind(value)}`); return query; },
      in(column, values) {
        if (column === 'integration_jobs.status') active = values;
        else clauses.push(`${ident(column)}=ANY(${bind(values)}::uuid[])`);
        return query;
      },
      limit(count) { cap = count; return query; },
      is(column, value) { assert.equal(value, null); clauses.push(`${ident(column)} IS NULL`); return query; },
      then(ok, fail) { return execute().then(ok, fail); },
    };
    return query;
  } }; } };
}

let db: PGlite;
before(async () => { db = await freshDatabase(); await db.exec(AGENT_INTEGRATION_TABLES_SQL); });
after(async () => { await db?.close(); });
const store = () => supabaseSourceStore(sourceDb(db));

async function seed(userId: string) {
  for (const provider of ['healthkit', 'google_calendar', 'youtube']) {
    const entry = INTEGRATION_CATALOG.find((e) => e.id === provider)!;
    const source = fixture.data.sources.find((s: { id: string }) => s.id === provider);
    const { rows } = await db.query<{ id: string }>('INSERT INTO integration_connections(user_id,provider_id,collection_mode) VALUES ($1,$2,$3) RETURNING id', [userId, provider, entry.collectionMode]);
    const id = rows[0]!.id;
    await db.query('INSERT INTO integration_sync_states(connection_id,last_success_at,last_attempt_at,last_error,consecutive_failures) VALUES ($1,$2,$3,$4,$5)', [id, source.lastReadAt, '2026-10-19T08:00:00Z', PRIVATE_ERROR, provider === 'youtube' ? 3 : 0]);
    await db.query("INSERT INTO source_items(user_id,connection_id,provider_object_type,provider_object_id,canonical_type,normalizer_version) VALUES ($1,$2,'test','test','test','test')", [userId, id]);
    if (provider === 'healthkit') await db.query("INSERT INTO integration_jobs(connection_id,job_type,status) VALUES ($1,'initial_backfill','running')", [id]);
  }
}

test('seeded scene matches all 19 fixture rows, ordered, without provider error text or agent calls', async () => {
  const user = await insertUser(db);
  await seed(user);
  const h = await startHarness({ sources: store() });
  try {
    const res = await h.request('GET', '/v2/sources', undefined, { Authorization: `Bearer ${h.asUser(user)}`, 'X-Time-Zone': 'Europe/London' });
    assert.equal(res.status, 200);
    assert.deepEqual(res.body, fixture);
    assert.equal(h.agentCalls.length, 0);
    assert.equal(JSON.stringify([res.body, h.logLines]).includes(PRIVATE_ERROR), false);
    const log = JSON.parse(h.logLines.at(-1)!);
    for (const [key, value] of Object.entries({ sources: 19, connected: 1, syncing: 1, needsYou: 1, unknownStatus: 0 })) assert.equal(log[key], value);
  } finally { await h.close(); }
});

test('empty caller never sees another user’s rows, and export imports are offered', async () => {
  await seed(await insertUser(db));
  const user = await insertUser(db);
  const h = await startHarness({ sources: store() });
  try {
    const res = await h.request('GET', '/v2/sources', undefined, { Authorization: `Bearer ${h.asUser(user)}` });
    assert.equal(res.status, 200);
    const sources = (res.body as typeof fixture).data.sources;
    assert.equal(sources.length, 19);
    assert.deepEqual(sources.map((s: { id: string }) => s.id), INTEGRATION_CATALOG.map((e) => e.id));
    for (const entry of INTEGRATION_CATALOG) {
      const source = sources.find((s: { id: string }) => s.id === entry.id);
      assert.equal(source.status, ['available', 'export_import'].includes(entry.availability) ? 'notConnected' : 'comingSoon');
      assert.equal(source.hasData, false);
      assert.equal(source.lastReadAt, null);
    }
  } finally { await h.close(); }
});

test('deleted and other users’ items do not count; future statuses are counted safely', async () => {
  const user = await insertUser(db);
  const other = await insertUser(db);
  await seed(user);
  await db.query('UPDATE source_items SET deleted_at=now() WHERE user_id=$1', [user]);
  const connections = await store().connections(user);
  assert.ok(connections.every((c) => !c.hasData));
  await db.query("INSERT INTO source_items(user_id,connection_id,provider_object_type,provider_object_id,canonical_type,normalizer_version) VALUES ($1,$2,'test','other','test','test')", [other, connections[0]!.id]);
  assert.ok((await store().connections(user)).every((c) => !c.hasData));
  // 106 constrains statuses today; emulate a future status after reading real rows.
  const h = await startHarness({ sources: { ...store(), connections: async (id) => (await store().connections(id)).map((c) => ({ ...c, status: 'future_status' })) } });
  try {
    const res = await h.request('GET', '/v2/sources', undefined, { Authorization: `Bearer ${h.asUser(user)}` });
    assert.equal(res.status, 200);
    assert.equal((res.body as typeof fixture).data.sources.filter((s: { status: string }) => s.status === 'unknown').length, 3);
    assert.equal(JSON.parse(h.logLines.at(-1)!).unknownStatus, 3);
    assert.equal(JSON.stringify([res.body, h.logLines]).includes(PRIVATE_ERROR), false);
  } finally { await h.close(); }
});

doorSuite({
  method: 'GET', path: '/v2/sources', bucket: 'read', invalid: { query: 'userId=other' },
  stores: () => ({ sources: store() }), headers: { 'X-Time-Zone': 'Europe/London' },
  setup: async (_h, user) => {
    await db.query('INSERT INTO users(id,apple_user_id) VALUES ($1,$2) ON CONFLICT DO NOTHING', [user, `sources-suite-${user}`]);
    await db.query('DELETE FROM integration_connections WHERE user_id=$1', [user]);
    await seed(user);
  },
  expect: () => fixture.data,
});
