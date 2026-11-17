import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test, { before, after } from 'node:test';
import { INTEGRATION_CATALOG } from '../src/services/integration-catalog.js';
import { supabaseSourceStore, type SourceDbClient, type SourceFilter } from '../src/sources/store.js';
import { supabaseOnboardingStore } from '../src/onboarding/store.js';
import { QUESTION_KEYS, type Given } from '../src/onboarding/profile.js';
import { freshDatabase, insertUser, type PGlite } from './support/database.js';
import { AGENT_INTEGRATION_TABLES_SQL } from './support/agent-tables.js';
import { createAgentRawContentColumns, pgliteOnboarding } from './support/pglite-onboarding.js';
import { startHarness } from './support/harness.js';
import { doorSuite } from './support/door-suite.js';

const fixture = (level: string) => JSON.parse(readFileSync(join(__dirname, `../../docs/team/contracts/fixtures/01/knows-you.${level}.json`), 'utf8'));

// The production source store reads, backed by real SQL.
function sourceDb(db: PGlite): SourceDbClient {
  return { from(table) { return { select(columns) {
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
  }, upsert() { throw new Error('knows-you never writes'); } }; } };
}


let db: PGlite;
before(async () => {
  db = await freshDatabase();
  await db.exec(AGENT_INTEGRATION_TABLES_SQL);
  await createAgentRawContentColumns(db);
});
after(async () => { await db?.close(); });
const stores = () => ({ sources: supabaseSourceStore(sourceDb(db)), onboarding: supabaseOnboardingStore(pgliteOnboarding(db)) });

async function answer(user: string, key: string, text = 'Test answer', given: Given = 'typed', moment = '2026-10-20T00:00:00Z') {
  await db.query(`INSERT INTO raw_content(user_id,content_type,content,metadata,content_date,processing_status)
    VALUES ($1,'onboarding_answer',$2,$3::jsonb,$4,'completed')`, [user, text, JSON.stringify({ questionKey: key, given }), moment]);
}

async function connection(user: string, provider: string, status = 'connected', failures = 0, running = false) {
  const entry = INTEGRATION_CATALOG.find((e) => e.id === provider)!;
  const { rows } = await db.query<{ id: string }>('INSERT INTO integration_connections(user_id,provider_id,collection_mode,status) VALUES ($1,$2,$3,$4) RETURNING id', [user, provider, entry.collectionMode, status]);
  const id = rows[0]!.id;
  await db.query('INSERT INTO integration_sync_states(connection_id,consecutive_failures) VALUES ($1,$2)', [id, failures]);
  if (running) await db.query("INSERT INTO integration_jobs(connection_id,job_type,status) VALUES ($1,'initial_backfill','running')", [id]);
}

async function seed(user: string, sources: number, answers: number, syncing = false) {
  for (const provider of ['healthkit', 'google_calendar', 'youtube'].slice(0, sources)) await connection(user, provider, 'connected', 0, syncing && provider === 'healthkit');
  for (const key of QUESTION_KEYS.slice(0, answers)) await answer(user, key);
}

async function expectMeter(user: string, expected: unknown) {
  const deps = stores();
  let reads = 0;
  const h = await startHarness({ ...deps, sources: { ...deps.sources, connections: (id) => { reads++; return deps.sources.connections(id); } } });
  try {
    const res = await h.request('GET', '/v2/knows-you', undefined, { Authorization: `Bearer ${h.asUser(user)}` });
    assert.equal(res.status, 200);
    assert.deepEqual(res.body, { success: true, data: expected });
    assert.equal(reads, 1, 'one connections read');
    assert.equal(h.agentCalls.length, 0);
    const log = JSON.parse(h.logLines.at(-1)!);
    const counts = expected as { level: string; connectedSources: number; answers: number };
    assert.equal(log.connected, counts.connectedSources);
    assert.equal('level' in log || 'answers' in log || 'connectedSources' in log, false);
    assert.equal(JSON.stringify(h.logLines).includes('Test answer'), false);
  } finally { await h.close(); }
}

for (const [level, sources, answers, syncing] of [
  ['little', 0, 2, false], ['better', 2, 7, true], ['well', 3, 9, false],
] as const) {
  test(`${level} scene matches the contract fixture`, async () => {
    const user = await insertUser(db);
    await seed(user, sources, answers, syncing);
    await expectMeter(user, fixture(level).data);
  });
}

test('needsYou and disconnected connections never count', async () => {
  const user = await insertUser(db);
  await connection(user, 'healthkit', 'connected', 3);
  await connection(user, 'google_calendar', 'disconnected');
  await expectMeter(user, { level: 'little', connectedSources: 0, answers: 0 });
});

test('latest per key counts once, excluding skipped, blank and unrecognised answers; retired keys count', async () => {
  const user = await insertUser(db);
  await answer(user, 'name.place');
  await answer(user, 'name.place', 'Test answer again', 'voice', '2026-10-21T00:00:00Z');
  await answer(user, 'care.most');
  await answer(user, 'care.most', 'Test answer', 'skipped', '2026-10-21T00:00:00Z');
  await answer(user, 'struggle', '  \n  ');
  await answer(user, 'high.low');
  await answer(user, 'unrecognised.key');
  await expectMeter(user, fixture('little').data);
});

test('another person’s rich connections and answers never count', async () => {
  await seed(await insertUser(db), 3, 9);
  await expectMeter(await insertUser(db), { level: 'little', connectedSources: 0, answers: 0 });
});

doorSuite({
  method: 'GET', path: '/v2/knows-you', bucket: 'read', invalid: { query: 'userId=other' }, stores,
  setup: async (_h, user) => {
    await db.query('INSERT INTO users(id,apple_user_id) VALUES ($1,$2) ON CONFLICT DO NOTHING', [user, `knows-you-suite-${user}`]);
    await db.query('DELETE FROM integration_connections WHERE user_id=$1', [user]);
    await db.query("DELETE FROM raw_content WHERE user_id=$1 AND content_type='onboarding_answer'", [user]);
    await seed(user, 2, 7, true);
  },
  expect: () => fixture('better').data,
});
