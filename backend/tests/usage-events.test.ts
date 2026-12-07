/**
 * Usage events (migration 048): the door log also kept as rows for the tester
 * dashboard, with nothing the log itself can't carry.
 */
import assert from 'node:assert/strict';
import test from 'node:test';
import { createLog, type DoorLogLine } from '../src/utils/log.js';
import { EventEmitter } from 'node:events';
import { createUsageWriter, flushOnShutdown, rowFromDoorLine, startUsagePurge, usageEventsEnabled, withUsage, USAGE_PURGE_BATCH, USAGE_RETENTION_DAYS, type UsageRow } from '../src/usage/events.js';
import { applyMigration, asServiceRole, freshDatabase, insertUser } from './support/database.js';

const USER = '9c1d6c0e-3f7a-4b8e-9d2a-1b2c3d4e5f60';
const ENTRY_TEXT = 'went for a long walk and thought about the move';
const NOW = Date.parse('2026-12-06T23:00:00Z');
const manual = () => {
  let run: (() => void) | null = null;
  return { every: (fn: () => void) => { run = fn; return () => { run = null; }; }, tick: () => run?.() };
};

test('a door line becomes one track row named after the door, with only the log\'s checked fields', () => {
  const row = rowFromDoorLine({ door: 'entries.create', userId: USER, status: 201, ms: 34, agentMs: 20, costUsd: 0.002, appVersion: '1.0 (42)' }, NOW);
  assert.deepEqual(row, {
    user_id: USER, source: 'server', kind: 'track', name: 'entries.create',
    properties: { status: 201, ms: 34, agentMs: 20, costUsd: 0.002 },
    app_version: '1.0 (42)', occurred_at: '2026-12-06T23:00:00.000Z',
  });
});

test('text smuggled into a line, even through a cast, never reaches the row', () => {
  const smuggled = { door: 'entries.create', userId: ENTRY_TEXT, status: 201, ms: 1, appVersion: ENTRY_TEXT, code: ENTRY_TEXT, note: ENTRY_TEXT } as unknown as DoorLogLine;
  const row = rowFromDoorLine(smuggled, NOW);
  assert.ok(row);
  assert.equal(JSON.stringify(row).includes(ENTRY_TEXT), false);
  assert.equal(row.user_id, null);
  assert.equal(row.app_version, null);
});

test('the polled meta door and malformed door names are not kept', () => {
  assert.equal(rowFromDoorLine({ door: 'meta', userId: null, status: 200, ms: 1 }, NOW), null);
  assert.equal(rowFromDoorLine({ door: ENTRY_TEXT, userId: USER, status: 200, ms: 1 }, NOW), null);
});

test('withUsage writes the stdout line exactly as before, then queues the row', () => {
  const lines: string[] = [];
  const rows: UsageRow[] = [];
  const plain: string[] = [];
  const line: DoorLogLine = { door: 'threads.reply', userId: USER, status: 200, ms: 9 };
  createLog((l) => plain.push(l)).door(line);
  withUsage(createLog((l) => lines.push(l)), { record: (r) => rows.push(r) }, () => NOW).door(line);
  assert.deepEqual(lines, plain);
  assert.equal(rows.length, 1);
  assert.equal(rows[0]?.name, 'threads.reply');
});

test('a writer that throws never reaches the request', () => {
  const lines: string[] = [];
  const tee = withUsage(createLog((l) => lines.push(l)), { record: () => { throw new Error('boom'); } }, () => NOW);
  assert.doesNotThrow(() => tee.door({ door: 'entries.create', userId: USER, status: 201, ms: 1 }));
  assert.equal(lines.length, 1);
});

test('the writer batches, keeps the newest rows when full, and counts what a failed write lost', async () => {
  const written: UsageRow[][] = [];
  const timer = manual();
  let fail = false;
  const reported: unknown[] = [];
  const writer = createUsageWriter({
    insert: async (rows) => { if (fail) throw new Error('usage insert failed (42P01)'); written.push(rows); },
    report: (err) => reported.push(err), batchSize: 3, maxQueue: 4, every: timer.every, now: () => NOW,
  });
  const row = (i: number): UsageRow => ({ user_id: USER, source: 'server', kind: 'track', name: `door.${i}`, properties: {}, app_version: null, occurred_at: new Date(NOW).toISOString() });
  writer.record(row(1));
  writer.record(row(2));
  assert.equal(written.length, 0, 'under a batch, nothing is written until the timer');
  timer.tick();
  await writer.flush();
  assert.deepEqual(written.map((b) => b.map((r) => r.name)), [['door.1', 'door.2']]);

  fail = true;
  for (let i = 3; i <= 4; i++) writer.record(row(i));
  await writer.flush();
  assert.equal(writer.dropped(), 2);
  assert.equal(reported.length, 1);
  writer.stop();
});

test('a failure no single row can fix (missing table, outage) is not retried row by row, and reports are throttled', async () => {
  let calls = 0;
  let clock = NOW;
  const reported: number[] = [];
  const timer = manual();
  const writer = createUsageWriter({
    insert: async () => { calls += 1; throw new Error('usage insert failed (42P01)'); },
    report: (_err, dropped) => reported.push(dropped), batchSize: 5, every: timer.every, now: () => clock,
  });
  const row = (n: string): UsageRow => ({ user_id: USER, source: 'server', kind: 'track', name: n, properties: {}, app_version: null, occurred_at: new Date(NOW).toISOString() });
  for (const n of ['a', 'b', 'c']) writer.record(row(n));
  await writer.flush();
  assert.equal(calls, 1, 'one call for the batch, no row-at-a-time retry');
  writer.record(row('d'));
  clock += 10_000;
  await writer.flush();
  assert.deepEqual(reported, [3], 'the second failure within a minute is not reported');
  writer.record(row('e'));
  clock += 60_000;
  await writer.flush();
  assert.deepEqual(reported, [3, 5]);
  assert.equal(writer.dropped(), 5);
});

test('the queue drops the oldest rows past its cap', async () => {
  const written: UsageRow[] = [];
  const timer = manual();
  const writer = createUsageWriter({ insert: async (rows) => { written.push(...rows); }, report: () => {}, batchSize: 100, maxQueue: 2, every: timer.every });
  for (let i = 1; i <= 4; i++) writer.record({ user_id: null, source: 'server', kind: 'track', name: `door.${i}`, properties: {}, app_version: null, occurred_at: new Date(NOW).toISOString() });
  await writer.flush();
  assert.deepEqual(written.map((r) => r.name), ['door.3', 'door.4']);
  assert.equal(writer.dropped(), 2);
});

test('only exactly "true" turns usage events on', () => {
  assert.equal(usageEventsEnabled('true'), true);
  for (const v of [undefined, '', '1', 'TRUE', 'yes', 'on']) assert.equal(usageEventsEnabled(v), false);
});

test('the purge asks for events older than 90 days', () => {
  const asked: string[] = [];
  const timer = manual();
  startUsagePurge({ purge: async (cutoff) => { asked.push(cutoff); return 0; }, now: () => NOW, report: () => {}, every: timer.every });
  assert.equal(USAGE_RETENTION_DAYS, 90);
  assert.deepEqual(asked, ['2026-09-07T23:00:00.000Z']);
});

test('the purge keeps asking while whole batches go, so a backlog is cleared', async () => {
  const left = [USAGE_PURGE_BATCH, USAGE_PURGE_BATCH, 12];
  let calls = 0;
  const timer = manual();
  startUsagePurge({ purge: async (_c, batch) => { calls += 1; assert.equal(batch, USAGE_PURGE_BATCH); return left.shift() ?? 0; }, now: () => NOW, report: () => {}, every: timer.every });
  await new Promise((r) => setImmediate(r));
  await new Promise((r) => setImmediate(r));
  assert.equal(calls, 3);
});

test('one bad row in a batch (a deleted person) loses only that row', async () => {
  const written: string[] = [];
  const timer = manual();
  const writer = createUsageWriter({
    insert: async (rows) => { if (rows.some((r) => r.user_id === 'gone')) throw new Error('usage insert failed (23503)'); written.push(...rows.map((r) => r.name)); },
    report: () => {}, batchSize: 10, every: timer.every,
  });
  for (const [name, user] of [['a', USER], ['b', 'gone'], ['c', USER]] as const) writer.record({ user_id: user, source: 'server', kind: 'track', name, properties: {}, app_version: null, occurred_at: new Date(NOW).toISOString() });
  await writer.flush();
  assert.deepEqual(written, ['a', 'c']);
  assert.equal(writer.dropped(), 1);
});

test('on SIGTERM the queue is written before the signal ends the process', async () => {
  const proc = Object.assign(new EventEmitter(), { pid: 4242, kill: (pid: number, sig: string) => { killed.push([pid, sig]); return true; } });
  const killed: [number, string][] = [];
  const order: string[] = [];
  flushOnShutdown({ stop: () => order.push('stop'), flush: async () => { order.push('flush'); } }, 50, proc as unknown as NodeJS.Process);
  proc.emit('SIGTERM');
  await new Promise((r) => setTimeout(r, 10));
  assert.deepEqual(order, ['stop', 'flush']);
  assert.deepEqual(killed, [[4242, 'SIGTERM']]);
  assert.equal(proc.listenerCount('SIGTERM'), 0, 'the second signal takes the default path');
});

test('migration 048: service_role writes and purges; rows go with the user; text and big rows are refused', async () => {
  const db = await freshDatabase();
  const userId = await insertUser(db);
  const row = rowFromDoorLine({ door: 'entries.create', userId, status: 201, ms: 34, appVersion: '1.0 (42)' }, NOW);
  assert.ok(row);
  await asServiceRole(db, async () => {
    await db.query(
      `INSERT INTO usage_events (user_id, source, kind, name, properties, app_version, occurred_at) VALUES ($1,$2,$3,$4,$5,$6,$7), ($1,'server','track','entries.create','{}',NULL,'2026-08-01T00:00:00Z')`,
      [row.user_id, row.source, row.kind, row.name, JSON.stringify(row.properties), row.app_version, row.occurred_at],
    );
    await assert.rejects(db.query(`INSERT INTO usage_events (user_id, source, kind, name, occurred_at) VALUES ($1,'server','track',$2,NOW())`, [userId, ENTRY_TEXT]));
    await assert.rejects(db.query(`INSERT INTO usage_events (user_id, source, kind, name, properties, occurred_at) VALUES ($1,'server','track','x',$2,NOW())`, [userId, JSON.stringify({ pad: 'x'.repeat(5000) })]));
    const purged = await db.query<{ n: number }>(`SELECT purge_usage_events('2026-09-07T23:00:00Z') AS n`);
    assert.equal(purged.rows[0]?.n, 1);
  });
  await db.query('DELETE FROM users WHERE id = $1', [userId]);
  const left = await db.query<{ n: number }>('SELECT COUNT(*)::int AS n FROM usage_events');
  assert.equal(left.rows[0]?.n, 0);
  await db.close();
});

// Supabase's default privileges also grant anon and authenticated every new table, so 048's REVOKE is what keeps
// them out. Granted the way Supabase grants first, then checked after 048.
test('migration 048: anon and authenticated have no access, even with Supabase\'s default grants', async () => {
  const db = await freshDatabase({ before: '048_usage_events.sql' });
  await db.exec('ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated');
  await db.exec('ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon, authenticated');
  await applyMigration(db, '048_usage_events.sql');
  for (const role of ['anon', 'authenticated']) {
    for (const priv of ['SELECT', 'INSERT', 'DELETE']) {
      const { rows } = await db.query<{ ok: boolean }>(`SELECT has_table_privilege($1, 'usage_events', $2) AS ok`, [role, priv]);
      assert.equal(rows[0]?.ok, false, `${role} ${priv}`);
    }
    const fn = await db.query<{ ok: boolean }>(`SELECT has_function_privilege($1, 'purge_usage_events(timestamptz, integer)', 'EXECUTE') AS ok`, [role]);
    assert.equal(fn.rows[0]?.ok, false, `${role} purge`);
  }
  await db.close();
});
