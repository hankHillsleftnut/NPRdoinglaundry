/**
 * Migration 047 and its production steps (performance audit part 1, batch P3),
 * on a real Postgres (PGlite) built the way staging is.
 *
 *   - The read-only check (deploy step 1) is RUN here, on a database without
 *     the brain's tables, with them, before the indexes, after them, with a
 *     half-built index and with the same index under another name. It is the
 *     file the founder pastes; an earlier check file was never run before it
 *     was handed over and failed.
 *   - Every CREATE INDEX CONCURRENTLY line (deploy step 2) is run on its own,
 *     as it must be in production, and is the migration's list word for word.
 *   - entries_today / entries_list / threads_list answer exactly what they did
 *     before 047, across daylight-saving days and odd zones, and the journal's
 *     read is planned on the new index.
 *   - sources_with_data and the policy rewrite (C20).
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { applyMigration, asServiceRole, freshDatabase, insertUser, type PGlite } from './support/database.js';
import { createPerfIndexBrainTables } from './support/perf-index-tables.js';

const FILE = '047_perf_indexes.sql';
const SUPABASE = join(__dirname, '..', '..', 'supabase');
const migration = readFileSync(join(SUPABASE, 'migrations', FILE), 'utf8');
const checkSql = readFileSync(join(SUPABASE, 'deploy', '047', '01-check-indexes.sql'), 'utf8');
const runsSql = readFileSync(join(SUPABASE, 'deploy', '047', '02-indexes-one-per-run.sql'), 'utf8');
const step3Sql = readFileSync(join(SUPABASE, 'deploy', '047', '03-functions-and-policies.sql'), 'utf8');
const usageSql = readFileSync(join(SUPABASE, 'deploy', '047', '04-index-usage-later.sql'), 'utf8');

/** The statements of a paste file, comments dropped: what each "run" sends. */
const statements = (sql: string) => sql.split('\n').filter((l) => !l.trim().startsWith('--')).join('\n').split(';').map((s) => s.trim()).filter(Boolean);
const squash = (s: string) => s.replace(/\s+/g, ' ').trim();
const nameOf = (s: string) => /INDEX (?:CONCURRENTLY )?IF NOT EXISTS (\w+)/.exec(s)![1]!;

/** The migration's list: the $ix$ entries, then the keyword index from its own block. */
const migrationIndexes = [...migration.matchAll(/\$ix\$(.*?)\$ix\$/gs)].map((m) => squash(m[1]!))
  .concat([...migration.matchAll(/^\s*(CREATE INDEX IF NOT EXISTS idx_raw_content_user_fts[^;]*);/gm)].map((m) => squash(m[1]!)));
const runs = statements(runsSql);
const indexRuns = runs.filter((s) => s.startsWith('CREATE INDEX'));

type CheckRow = { run: number; index_name: string; table_name: string; status: string; found_definition: string | null; all_indexes_on_table: string | null };
/** Runs a paste file's one statement inside a READ ONLY transaction: Postgres itself refuses it if it writes anything. */
async function readOnly<T>(db: PGlite, sql: string): Promise<T[]> {
  await db.exec('BEGIN TRANSACTION READ ONLY');
  try {
    return (await db.query<T>(sql)).rows;
  } finally {
    await db.exec('ROLLBACK');
  }
}
const check = (db: PGlite) => readOnly<CheckRow>(db, checkSql);
const statusOf = (rows: CheckRow[]) => Object.fromEntries(rows.map((r) => [r.index_name, r.status]));

test('the production list is the migration\'s list, one statement per run, nothing that drops', () => {
  assert.equal(migrationIndexes.length, 20);
  assert.deepEqual(indexRuns.map((s) => squash(s).replace('CREATE INDEX CONCURRENTLY ', 'CREATE INDEX ')), migrationIndexes, 'same indexes, same order, same definitions');
  for (const s of indexRuns) assert.match(s, /^CREATE INDEX CONCURRENTLY IF NOT EXISTS /);
  assert.deepEqual(runs.filter((s) => !s.startsWith('CREATE INDEX')), ['CREATE EXTENSION IF NOT EXISTS btree_gin WITH SCHEMA extensions']);
  // Each numbered block holds exactly one statement, and the numbers run 1..N with no gap.
  const blocks = runsSql.split(/^-- RUN /m).slice(1);
  assert.equal(blocks.length, runs.length);
  blocks.forEach((b, i) => {
    assert.match(b, new RegExp(`^${i + 1} of ${runs.length} `), `block ${i + 1} is numbered`);
    assert.equal(statements(b.slice(b.indexOf('\n'))).length, 1, `run ${i + 1} is one statement`);
  });
  for (const sql of [migration, runsSql, checkSql, usageSql]) {
    assert.equal(statements(sql).filter((s) => /^\s*DROP\b/i.test(s)).length, 0, 'no DROP is ever a statement (C21 stays a comment)');
  }
  assert.match(runsSql, /^--\s+-- DROP INDEX CONCURRENTLY IF EXISTS idx_daily_briefs_user_date;$/m, 'the C21 drop is there only as a comment');
  // Step 3 is the migration from its section 2 on, word for word, in one transaction, and builds no index.
  const fromSection2 = migration.slice(migration.indexOf("-- ---------------------------------------------------------------------------\n-- 2. The journal's reads"));
  assert.ok(fromSection2.length > 5000 && !/CREATE (UNIQUE )?INDEX/.test(fromSection2));
  const step3Body = step3Sql.slice(step3Sql.indexOf("BEGIN;\nSET LOCAL lock_timeout = '5s';\n\n") + "BEGIN;\nSET LOCAL lock_timeout = '5s';\n\n".length);
  assert.equal(step3Body, `${fromSection2}\nCOMMIT;\n`);
  assert.equal(statements(step3Sql).filter((x) => /^CREATE (UNIQUE )?INDEX/i.test(x)).length, 0);
  // The check names every index the steps build, with the run that builds it.
  const expected = [...checkSql.matchAll(/^\s+\((\d+), '(\w+)', '(\w+)'/gm)].map((m) => ({ run: Number(m[1]), name: m[2]!, table: m[3]! }));
  assert.deepEqual(expected.map((e) => e.name), indexRuns.map(nameOf));
  for (const e of expected) {
    assert.equal(nameOf(runs[e.run - 1]!), e.name, `the check sends ${e.name} to run ${e.run}`);
    assert.match(runs[e.run - 1]!, new RegExp(` ON ${e.table} `));
  }
  // Read-only files are one statement each (the SQL editor shows one result) and only read.
  for (const sql of [checkSql, usageSql]) {
    const s = statements(sql);
    assert.equal(s.length, 1);
    assert.match(s[0]!, /^(WITH|SELECT)\b/);
    // Outside its quoted text (the check prints a DROP line for a broken index) it names no writing command.
    assert.doesNotMatch(s[0]!.replace(/'(?:[^']|'')*'/g, "''"), /\b(INSERT|UPDATE|DELETE|CREATE|ALTER|DROP|TRUNCATE|GRANT|REVOKE)\b/);
  }
});

test('the check runs on a database without the brain\'s tables, and 047 applies there', async () => {
  const db = await freshDatabase({ before: FILE });
  try {
    const before = statusOf(await check(db));
    assert.equal(before.idx_raw_content_user_type_at, 'missing: run 1');
    assert.equal(before.idx_podcast_episodes_user_status_created, 'missing: run 7');
    assert.equal(before.idx_conversation_turns_raw_content, 'skip: table conversation_turns is not in this database');
    assert.equal(before.idx_daily_briefs_audio_ready, 'skip: table daily_briefs is not in this database');
    assert.equal(before.idx_raw_content_user_pending_new, 'skip: column next_attempt_at is not in this database');
    assert.equal(before.idx_raw_content_user_no_embedding, 'skip: column embedding is not in this database');
    assert.equal(before.idx_raw_content_user_fts, 'missing: run 20, then run 21');

    await applyMigration(db, FILE);
    const after = statusOf(await check(db));
    for (const name of ['idx_raw_content_user_type_at', 'idx_raw_content_user_created', 'idx_podcast_episodes_user_status_created',
      'idx_raw_content_user_outstanding', 'idx_raw_content_user_type_created', 'idx_raw_content_onboarding_profile_created', 'idx_raw_content_created_user']) {
      assert.equal(after[name], 'present', name);
    }
    assert.equal(after.idx_conversation_turns_raw_content, before.idx_conversation_turns_raw_content, 'a missing table is skipped, not an error');
    assert.equal(after.idx_raw_content_user_pending_new, before.idx_raw_content_user_pending_new, 'a missing column is skipped, not an error');
    assert.equal(after.idx_raw_content_user_fts, before.idx_raw_content_user_fts, 'no btree_gin here: the keyword index is skipped, not an error');
    await applyMigration(db, FILE); // twice is the same as once
    assert.deepEqual(statusOf(await check(db)), after);
    assert.ok((await readOnly(db, usageSql)).length > 0, 'the usage query runs');
  } finally {
    await db.close();
  }
});

test('production order on the full schema: check, each run on its own, check, then 047', async () => {
  const db = await freshDatabase({ before: FILE, btreeGin: true });
  try {
    await createPerfIndexBrainTables(db);
    await db.exec('CREATE SCHEMA IF NOT EXISTS extensions'); // Supabase has it; the extension run names it
    const first = await check(db);
    assert.equal(first.length, 20);
    for (const r of first) {
      assert.equal(r.status, r.index_name === 'idx_raw_content_user_fts' ? 'missing: run 20, then run 21' : `missing: run ${r.run}`, r.index_name);
      assert.ok(r.all_indexes_on_table, `${r.table_name} lists what it already has`);
    }
    // One statement per call, outside any transaction: the only way CONCURRENTLY runs.
    for (const [i, statement] of runs.entries()) {
      await db.query(statement);
      const now = statusOf(await check(db));
      if (statement.startsWith('CREATE INDEX')) assert.equal(now[nameOf(statement)], 'present', `after run ${i + 1}`);
      else assert.equal(now.idx_raw_content_user_fts, 'missing: run 21', 'the extension is in, the index is next');
    }
    const built = await check(db);
    for (const r of built) assert.equal(r.status, 'present', r.index_name);
    // The check's own "same index under another name" text is what Postgres prints for each of them.
    const want = Object.fromEntries([...checkSql.matchAll(/^\s+\(\d+, '(\w+)', '\w+', '[\w,]+', '(.*)'\),?$/gm)].map((m) => [m[1]!, m[2]!.replace(/''/g, "'")]));
    for (const r of built) assert.equal(r.found_definition!.replace(/^CREATE INDEX \S+ ON /, ''), want[r.index_name], r.index_name);
    for (const statement of runs) await db.query(statement); // a second pass changes nothing
    // Step 3, as pasted. After it the database is what the migration alone would have made: applying 047 changes nothing.
    await db.exec(step3Sql);
    const everything = async () => ({
      indexes: (await db.query(`SELECT indexname, indexdef FROM pg_indexes WHERE schemaname = 'public' ORDER BY 1`)).rows,
      functions: (await db.query(`SELECT proname, pg_get_functiondef(oid) AS def, proacl::text AS acl FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname IN ('entries_today', 'entries_list', 'threads_list', 'sources_with_data') ORDER BY 1`)).rows,
      policies: (await db.query(`SELECT tablename, policyname, qual, with_check FROM pg_policies WHERE schemaname = 'public' ORDER BY 1, 2`)).rows,
    });
    const afterSteps = await everything();
    assert.equal(afterSteps.functions.length, 4);
    for (const f of afterSteps.functions as { proname: string; def: string }[]) {
      if (f.proname !== 'sources_with_data') assert.match(f.def, /v_before|v_from/, `${f.proname} is the 047 version`);
    }
    await applyMigration(db, FILE);
    assert.deepEqual(await everything(), afterSteps, 'after steps 2 and 3, 047 itself changes nothing');
    assert.ok((await readOnly(db, usageSql)).length >= 20);
  } finally {
    await db.close();
  }
});

test('the check tells a half-built index and a same-shaped index under another name', async () => {
  const db = await freshDatabase({ before: FILE });
  try {
    await createPerfIndexBrainTables(db);
    await db.query('CREATE INDEX made_by_hand ON raw_content (user_id, created_at DESC)');
    await db.query('CREATE INDEX idx_question_answers_user ON question_answers (user_id)');
    // What an interrupted CREATE INDEX CONCURRENTLY leaves behind.
    await db.query(`UPDATE pg_index SET indisvalid = false WHERE indexrelid = 'idx_question_answers_user'::regclass`);
    const s = statusOf(await check(db));
    assert.equal(s.idx_raw_content_user_created, 'present as made_by_hand');
    assert.equal(s.idx_question_answers_user, 'BROKEN: first run  DROP INDEX CONCURRENTLY IF EXISTS idx_question_answers_user  on its own, then run 15');
    assert.equal(s.idx_raw_content_user_type_at, 'missing: run 1');
  } finally {
    await db.close();
  }
});

// ── B1: the same answers as before 047 ──────────────────────────────────────

const TYPES = ['journal_entry', 'voice_journal', 'conversation', 'shared_link'];
const ZONES = ['UTC', 'America/New_York', 'America/Havana', 'Europe/London', 'Asia/Kolkata', 'Australia/Lord_Howe', 'Pacific/Kiritimati', 'Pacific/Apia'];
// Clock changes in 2026: Havana and New York (8 Mar, 1 Nov; Havana's is AT midnight), London (29 Mar, 25 Oct), Lord Howe (5 Apr, 4 Oct, half an hour).
const DAYS = ['2026-03-08', '2026-03-29', '2026-04-05', '2026-10-04', '2026-10-25', '2026-11-01', '2026-11-14'];

async function seedJournal(db: PGlite, user: string, other: string): Promise<void> {
  let n = 0;
  for (const day of DAYS) {
    const base = Date.parse(`${day}T00:00:00.000Z`);
    // Every 47 minutes from a day and a half before to a day and a half after: both sides of every zone's midnight.
    for (let m = -36 * 60; m <= 36 * 60; m += 47) {
      n += 1;
      const at = new Date(base + m * 60_000 + (n % 7) * 1_001).toISOString();
      const type = n % 11 === 0 ? 'gmail' : TYPES[n % TYPES.length]!;
      // Some rows carry their own moment (content_date) and were stored later; some have only created_at.
      const [contentDate, createdAt] = n % 3 === 0 ? [null, at] : [at, new Date(Date.parse(at) + 90_000).toISOString()];
      await db.query(
        `INSERT INTO raw_content (user_id, content_type, content, content_date, created_at, metadata, processing_status)
         VALUES ($1, $2, $3, $4, $5, $6, 'completed')`,
        [n % 13 === 0 ? other : user, type, `entry ${n} ${n % 5 === 0 ? 'canal walk' : 'plain'}`, contentDate, createdAt, JSON.stringify(n % 4 === 0 ? { client_entry_id: `c-${n}` } : {})],
      );
    }
  }
  // Rows sharing one moment to the microsecond: the cursor's tie-break on id.
  for (let i = 0; i < 9; i++) {
    await db.query(`INSERT INTO raw_content (user_id, content_type, content, content_date, created_at) VALUES ($1, 'journal_entry', $2, '2026-11-01T04:30:00.123456Z', '2026-11-01T04:30:00.123456Z')`, [user, `tie ${i}`]);
  }
  // Real threads next to the older entries (threads_list merges the two).
  for (let i = 1; i <= 12; i++) {
    const at = new Date(Date.parse('2026-11-01T00:00:00.000Z') + i * 3_600_000 * 5).toISOString();
    const id = `30000000-0000-4000-8000-0000000000${String(i).padStart(2, '0')}`;
    await db.query(`SELECT thread_send($1,$2,$3,'journal_entry',$4,$5,$6,NULL,'UTC',$5,$7,'journal',NULL,$8)`, [user, id, id, `thread ${i}`, at, `hash ${i}`, i, TYPES]);
  }
}

/** Everything the three functions answer for this person: every zone and day, and every page of both lists. */
async function everyAnswer(db: PGlite, user: string): Promise<Record<string, unknown>> {
  const out: Record<string, unknown> = {};
  const one = async (sql: string, args: unknown[]) => (await db.query<{ r: any }>(sql, args)).rows[0]!.r;
  for (const zone of ZONES) {
    for (const day of DAYS) {
      for (const hour of ['00:00:00', '04:59:59', '12:00:00', '23:30:00']) {
        const now = `${day}T${hour}.000Z`;
        for (const limit of [500, 3]) {
          out[`today ${zone} ${now} ${limit}`] = await one(`SELECT entries_today($1,$2,$3,$4,$5) AS r`, [user, TYPES, zone, now, limit]);
        }
      }
    }
  }
  for (const [label, pattern] of [['all', null], ['search', '%canal%']] as const) {
    let cursor: { us: string | null; id: string | null } = { us: null, id: null };
    for (let page = 0; page < 500; page++) {
      const r = await one(`SELECT entries_list($1,$2,'America/New_York',$3,$4,$5,$6) AS r`, [user, TYPES, 23, cursor.us, cursor.id, pattern]);
      out[`list ${label} ${page}`] = r;
      const last = r.entries[r.entries.length - 1];
      if (r.entries.length < 23 || !last) break;
      cursor = { us: String(last.at_us), id: last.id };
    }
  }
  let cursor: { us: string | null; id: string | null } = { us: null, id: null };
  for (let page = 0; page < 500; page++) {
    const r = await one(`SELECT threads_list($1,$2,'Asia/Kolkata',$3,$4,$5) AS r`, [user, TYPES, 19, cursor.us, cursor.id]);
    out[`threads ${page}`] = r;
    const last = r.threads[r.threads.length - 1];
    if (r.threads.length < 19 || !last) break;
    cursor = { us: String(last.at_us), id: last.id };
  }
  // A cursor between two rows, at the far past, and at the far future.
  for (const us of ['1', '1793491200123456', '9007199254740991']) {
    out[`list at ${us}`] = await one(`SELECT entries_list($1,$2,'UTC',10,$3,$4,NULL) AS r`, [user, TYPES, us, '80000000-0000-4000-8000-000000000000']);
    out[`threads at ${us}`] = await one(`SELECT threads_list($1,$2,'UTC',10,$3,$4) AS r`, [user, TYPES, us, '80000000-0000-4000-8000-000000000000']);
  }
  out['no user'] = [
    await one(`SELECT entries_today($1,$2,'UTC',now(),5) AS r`, ['90000000-0000-4000-8000-000000000000', TYPES]),
    await one(`SELECT entries_list($1,$2,'UTC',5,NULL,NULL,NULL) AS r`, ['90000000-0000-4000-8000-000000000000', TYPES]),
    await one(`SELECT threads_list($1,$2,'UTC',5,NULL,NULL) AS r`, ['90000000-0000-4000-8000-000000000000', TYPES]),
  ];
  return out;
}

test('B1: entries_today, entries_list and threads_list answer exactly what they did before 047', async () => {
  const db = await freshDatabase({ before: FILE });
  try {
    const user = await insertUser(db), other = await insertUser(db);
    await seedJournal(db, user, other);
    const before = await everyAnswer(db, user);
    // The seed is worth comparing: days with entries, days at a clock change, several pages of each list.
    const todays = Object.entries(before).filter(([k]) => k.startsWith('today ') && k.endsWith(' 500')).map(([, v]) => (v as { entries: unknown[] }).entries.length);
    assert.ok(todays.filter((n) => n > 20).length > 100 && new Set(todays).size > 5, 'full days, of different lengths');
    assert.ok(Object.keys(before).filter((k) => k.startsWith('list all ')).length > 10);
    assert.ok(Object.keys(before).filter((k) => k.startsWith('threads ')).length > 10);
    await applyMigration(db, FILE);
    const after = await everyAnswer(db, user);
    assert.deepEqual(Object.keys(after), Object.keys(before));
    for (const key of Object.keys(before)) assert.deepEqual(after[key], before[key], key);
    // Still service_role only.
    for (const fn of ['entries_today(uuid,text[],text,timestamptz,int)', 'entries_list(uuid,text[],text,int,bigint,uuid,text)', 'threads_list(uuid,text[],text,int,bigint,uuid)', 'sources_with_data(uuid)']) {
      const { rows } = await db.query<{ role: string; ok: boolean }>(`SELECT r AS role, has_function_privilege(r, $1, 'EXECUTE') AS ok FROM unnest(ARRAY['anon','authenticated','service_role']) r`, [fn]);
      assert.deepEqual(rows, [{ role: 'anon', ok: false }, { role: 'authenticated', ok: false }, { role: 'service_role', ok: true }], fn);
    }
  } finally {
    await db.close();
  }
});

test('B1: the journal\'s day read is planned on the new index, not on all of the person\'s rows', async () => {
  const db = await freshDatabase();
  try {
    // Twelve people, each with a mailbox: 3,000 Gmail rows and a few journal entries a day.
    let user = '';
    for (let i = 0; i < 12; i++) {
      user = await insertUser(db);
      await db.query(
        `INSERT INTO raw_content (user_id, content_type, content, content_date, created_at)
         SELECT $1, CASE WHEN g % 40 = 0 THEN 'journal_entry' ELSE 'gmail' END, 'row ' || g, t, t
           FROM generate_series(1, 3000) g, LATERAL (SELECT '2026-11-14T12:00:00Z'::timestamptz - g * INTERVAL '20 minutes' AS t) x`, [user]);
    }
    await db.exec('ANALYZE raw_content');
    const plan = async (where: string) => (await db.query<{ 'QUERY PLAN': string }>(
      `EXPLAIN SELECT id FROM raw_content WHERE user_id = '${user}' AND content_type = ANY(ARRAY['journal_entry','voice_journal','conversation','shared_link']) AND ${where}
        ORDER BY COALESCE(content_date, created_at) DESC, id DESC LIMIT 200`)).rows.map((r) => r['QUERY PLAN']).join('\n');
    const day = `(COALESCE(content_date, created_at) AT TIME ZONE 'America/New_York')::date = '2026-11-13'`;
    const ranged = await plan(`COALESCE(content_date, created_at) >= '2026-11-12T05:00:00Z' AND COALESCE(content_date, created_at) < '2026-11-15T05:00:00Z' AND ${day}`);
    assert.match(ranged, /idx_raw_content_user_type_at/);
    assert.match(ranged, /Index Cond: .*COALESCE\(content_date, created_at\) >= /s, 'the range bounds the index read');
    const cursor = await plan(`COALESCE(content_date, created_at) <= '2026-10-01T00:00:00Z'`);
    assert.match(cursor, /idx_raw_content_user_type_at/);
    assert.match(cursor, /Index Cond: .*COALESCE\(content_date, created_at\) <= /s, 'a page starts at its cursor');
  } finally {
    await db.close();
  }
});

test('C8: search_person\'s keyword read, unchanged, is planned on the per-person index when both exist', async () => {
  const db = await freshDatabase({ btreeGin: true });
  try {
    // The brain's own keyword index (its 145), which finds everyone's matching rows.
    await db.exec(`CREATE INDEX idx_raw_content_fts ON raw_content USING gin (to_tsvector('english', coalesce(content, '')))`);
    let user = '';
    // A large mailbox each (12,000 rows). Measured here: at 6,000 rows a person the planner still reads that person's rows through a plain user index and filters, so this index starts to pay around 10,000.
    for (let i = 0; i < 3; i++) {
      user = await insertUser(db);
      await db.query(
        `INSERT INTO raw_content (user_id, content_type, content)
         SELECT $1, 'gmail', CASE WHEN g % 60 = 0 THEN 'the canal walk was long ' ELSE 'quarterly invoice attached ' END || g FROM generate_series(1, 12000) g`, [user]);
    }
    await db.exec('ANALYZE raw_content');
    assert.equal((await db.query(`SELECT 1 FROM pg_indexes WHERE indexname = 'idx_raw_content_user_fts'`)).rows.length, 1, '047 built it (btree_gin is installable here)');
    // kw_items of search_person (brain 147), word for word.
    const plan = (await db.query<{ 'QUERY PLAN': string }>(
      `EXPLAIN WITH q AS (SELECT websearch_to_tsquery('english', 'canal or walk') AS tsq)
       SELECT 'item'::TEXT AS kind, r.id, row_number() OVER (ORDER BY ts_rank_cd(to_tsvector('english', coalesce(r.content, '')), q.tsq) DESC) AS rnk
         FROM raw_content r, q
        WHERE r.user_id = '${user}' AND to_tsvector('english', coalesce(r.content, '')) @@ q.tsq
        LIMIT 100`)).rows.map((r) => r['QUERY PLAN']).join('\n');
    assert.match(plan, /idx_raw_content_user_fts/);
    assert.doesNotMatch(plan, /idx_raw_content_fts\b/);
  } finally {
    await db.close();
  }
});

// ── B8: sources_with_data ───────────────────────────────────────────────────

test('B8: sources_with_data names the person\'s connections that hold live items; null without the brain\'s tables', async () => {
  const db = await freshDatabase();
  try {
    const sam = await insertUser(db), other = await insertUser(db);
    const ask = (user: string) => asServiceRole(db, async () => (await db.query<{ r: string[] | null }>(`SELECT sources_with_data($1) AS r`, [user])).rows[0]!.r);
    assert.equal(await ask(sam), null, 'no integration tables: null, so the store probes the old way');
    await createPerfIndexBrainTables(db);
    assert.deepEqual(await ask(sam), []);
    const connection = async (user: string, provider: string) => (await db.query<{ id: string }>(
      `INSERT INTO integration_connections (user_id, provider_id, collection_mode) VALUES ($1, $2, 'oauth_api') RETURNING id`, [user, provider])).rows[0]!.id;
    const item = (user: string, conn: string, key: string, deleted = false) => db.query(
      `INSERT INTO source_items (user_id, connection_id, provider_object_type, provider_object_id, canonical_type, normalizer_version, deleted_at)
       VALUES ($1, $2, 'message', $3, 'email', 'v1', $4)`, [user, conn, key, deleted ? '2026-11-01T00:00:00Z' : null]);
    const withItems = await connection(sam, 'gmail'), onlyDeleted = await connection(sam, 'google_calendar'), empty = await connection(sam, 'google_docs');
    const theirs = await connection(other, 'gmail');
    await item(sam, withItems, 'a'); await item(sam, withItems, 'b');
    await item(sam, onlyDeleted, 'a', true);
    await item(other, theirs, 'a');
    assert.deepEqual(await ask(sam), [withItems]);
    assert.deepEqual(await ask(other), [theirs]);
    assert.ok(empty);
  } finally {
    await db.close();
  }
});

// ── C20: policies ───────────────────────────────────────────────────────────

test('C20: policies call auth.uid() once per statement; who sees what is unchanged; running again changes nothing', async () => {
  const db = await freshDatabase({ before: FILE });
  try {
    const sam = await insertUser(db), other = await insertUser(db);
    // Supabase's auth.uid(): the signed-in person from the request's claims.
    await db.exec(`CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
      GRANT USAGE ON SCHEMA auth TO authenticated; GRANT EXECUTE ON FUNCTION auth.uid() TO authenticated;`);
    // The brain's three shapes (its 100-113): a plain owner test, an owner test through a parent row, and a write check.
    await db.exec(`
      CREATE TABLE c20_parent (id UUID PRIMARY KEY DEFAULT uuid_generate_v4(), user_id UUID NOT NULL);
      CREATE TABLE c20_child (id UUID PRIMARY KEY DEFAULT uuid_generate_v4(), connection_id UUID NOT NULL REFERENCES c20_parent(id));
      CREATE TABLE c20_notes (id UUID PRIMARY KEY DEFAULT uuid_generate_v4(), user_id UUID NOT NULL, body TEXT);
      ALTER TABLE c20_parent ENABLE ROW LEVEL SECURITY; ALTER TABLE c20_child ENABLE ROW LEVEL SECURITY; ALTER TABLE c20_notes ENABLE ROW LEVEL SECURITY;
      CREATE POLICY "Users can view own parents" ON c20_parent FOR SELECT USING (user_id = auth.uid());
      CREATE POLICY "Users can view own children" ON c20_child FOR SELECT TO authenticated
        USING (EXISTS (SELECT 1 FROM c20_parent c WHERE c.id = connection_id AND c.user_id = auth.uid()));
      CREATE POLICY "Users write own notes" ON c20_notes FOR ALL TO authenticated USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id AND body IS NOT NULL);
      CREATE POLICY "Already wrapped" ON c20_notes FOR SELECT TO anon USING (user_id = (SELECT auth.uid()));
      CREATE POLICY "No uid at all" ON c20_notes FOR SELECT TO anon USING (body = 'public');
      GRANT SELECT, INSERT ON c20_parent, c20_child, c20_notes TO authenticated;`);
    for (const u of [sam, other]) {
      const { rows } = await db.query<{ id: string }>(`INSERT INTO c20_parent (user_id) VALUES ($1) RETURNING id`, [u]);
      await db.query(`INSERT INTO c20_child (connection_id) VALUES ($1), ($1)`, [rows[0]!.id]);
      await db.query(`INSERT INTO c20_notes (user_id, body) VALUES ($1, 'mine')`, [u]);
    }
    const policies = async () => (await db.query<{ tablename: string; policyname: string; cmd: string; roles: string; qual: string | null; with_check: string | null }>(
      `SELECT tablename, policyname, cmd, roles::text, qual, with_check FROM pg_policies WHERE schemaname = 'public' ORDER BY tablename, policyname`)).rows;
    const bare = (text: string | null) => (text ?? '').replace(/SELECT auth\.uid\(\)/g, '').includes('auth.uid()');
    /** What a signed-in person can see and write. */
    const seenBy = async (user: string) => {
      await db.exec(`SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', '${user}', false);`);
      try {
        const count = async (t: string) => Number((await db.query<{ n: string }>(`SELECT count(*) AS n FROM ${t}`)).rows[0]!.n);
        const canWrite = async (owner: string, body: string | null) => db.query(`INSERT INTO c20_notes (user_id, body) VALUES ($1, $2)`, [owner, body]).then(() => true, () => false);
        const out = { parents: await count('c20_parent'), children: await count('c20_child'), notes: await count('c20_notes'), writesOthers: await canWrite(user === sam ? other : sam, 'x'), writesNull: await canWrite(user, null) };
        return out;
      } finally {
        await db.exec(`RESET ROLE; SELECT set_config('request.jwt.claim.sub', '', false);`);
      }
    };
    const before = await policies();
    assert.ok(before.filter((p) => bare(p.qual) || bare(p.with_check)).length >= 3);
    const sawBefore = [await seenBy(sam), await seenBy(other)];
    assert.deepEqual(sawBefore[0], { parents: 1, children: 2, notes: 1, writesOthers: false, writesNull: false });

    await applyMigration(db, FILE);
    const after = await policies();
    assert.deepEqual(after.map((p) => [p.tablename, p.policyname, p.cmd, p.roles]), before.map((p) => [p.tablename, p.policyname, p.cmd, p.roles]), 'same policies, same commands, same roles');
    for (const p of after) assert.ok(!bare(p.qual) && !bare(p.with_check), `${p.policyname}: ${p.qual} / ${p.with_check}`);
    const untouched = (name: string) => assert.deepEqual(after.find((p) => p.policyname === name), before.find((p) => p.policyname === name), name);
    untouched('Already wrapped'); untouched('No uid at all');
    assert.deepEqual([await seenBy(sam), await seenBy(other)], sawBefore, 'each person sees and may write exactly what they could');

    await applyMigration(db, FILE);
    assert.deepEqual(await policies(), after, 'a second run rewrites nothing');
  } finally {
    await db.close();
  }
});
