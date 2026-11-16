/**
 * Migration 041 (journal threads; changes 6 and 36, F120 and F137), on a
 * database built the way staging is. Cases 1 to 15 of
 * pipeline/state/research/threads-14nov.md §10, plus the change-36 update:
 * a thread records why and when it began, the journal's tail is readable for
 * break detection, and the brain's thread context marks whose words each turn is.
 * Written, never applied by an agent.
 */
import assert from 'node:assert/strict';
import test, { before } from 'node:test';
import { asServiceRole, freshDatabase, insertUser, type PGlite } from './support/database.js';
import { createAgentSpendLedger } from './support/agent-tables.js';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
const migration = readFileSync(join(__dirname, '..', '..', 'supabase', 'migrations', '041_journal_threads.sql'), 'utf8');
import { pgliteRpc } from './support/pglite-rpc.js';
import { supabaseSpendGate, type LedgerDbClient } from '../src/threads/spend.js';

let db: PGlite; let alice: string; let bob: string;
const TYPES = ['journal_entry', 'voice_journal', 'conversation', 'shared_link'];
const T1 = '10000000-0000-4000-8000-000000000001';
const M = (n: number) => `20000000-0000-4000-8000-00000000000${n}`;
const NOW = '2026-11-14T10:00:00.000Z';
const q = async <T = any>(sql: string, args: unknown[]) => asServiceRole(db, async () => (await db.query<{ r: T }>(sql, args)).rows[0]!.r);
const send = (user: string, thread: string, id: string, text: string, seq: number, now = NOW, hash = text) =>
  q(`SELECT thread_send($1,$2,$3,'journal_entry',$4,$5,$6,NULL,'UTC',$5,$7,'journal',NULL,$8) AS r`, [user, thread, id, text, now, hash, seq, TYPES]);

before(async () => { db = await freshDatabase(); alice = await insertUser(db); bob = await insertUser(db); });

test('send, replay, mismatch, other thread, other person', async () => {
  const a = await send(alice, T1, M(1), 'first', 1);
  assert.equal(a.outcome, 'created'); assert.equal(a.message.position, 1); assert.equal(a.message.id, M(1));
  const again = await send(alice, T1, M(1), 'first', 1);
  assert.equal(again.outcome, 'replayed'); assert.equal(again.message.position, 1);
  assert.equal((await send(alice, T1, M(1), 'other words', 1)).outcome, 'mismatch');
  assert.equal((await send(alice, '10000000-0000-4000-8000-000000000002', M(1), 'first', 1)).outcome, 'mismatch');
  assert.equal((await send(bob, T1, M(9), 'hi', 1)).outcome, 'not_found');
  assert.equal((await db.query(`SELECT 1 FROM raw_content WHERE user_id = $1`, [bob])).rows.length, 0, 'nothing stored for the refused send');
  const b = await send(alice, T1, M(2), 'second', 2);
  assert.equal(b.message.position, 2);
  assert.equal((await db.query(`SELECT 1 FROM raw_content WHERE user_id = $1`, [alice])).rows.length, 2);
});

test('reply: begin, pending, finish once, done; silent', async () => {
  const b = await q(`SELECT thread_reply_begin($1,$2,$3,75,$4) AS r`, [alice, T1, M(1), NOW]);
  assert.equal(b.outcome, 'new'); assert.equal(b.text, 'first');
  assert.equal((await q(`SELECT thread_reply_begin($1,$2,$3,75,$4) AS r`, [alice, T1, M(1), NOW])).outcome, 'pending');
  assert.equal((await q(`SELECT thread_reply_begin($1,$2,$3,75,$4) AS r`, [alice, T1, M(1), '2026-11-14T10:02:00.000Z'])).outcome, 'stale');
  const f = await q(`SELECT thread_reply_finish($1,$2,$3,$4,$5) AS r`, [alice, T1, M(1), JSON.stringify({ text: 'A reply.', intent: 'chat', used: [] }), NOW]);
  assert.equal(f.reply.position, 3); assert.equal(f.reply.role, 'retro'); assert.equal(f.reply.reply_to, M(1));
  const f2 = await q(`SELECT thread_reply_finish($1,$2,$3,$4,$5) AS r`, [alice, T1, M(1), JSON.stringify({ text: 'Another.', intent: 'chat', used: [] }), NOW]);
  assert.equal(f2.reply.text, 'A reply.');
  assert.equal((await q(`SELECT thread_reply_begin($1,$2,$3,75,$4) AS r`, [alice, T1, M(1), NOW])).outcome, 'done');
  await q(`SELECT thread_reply_begin($1,$2,$3,75,$4) AS r`, [alice, T1, M(2), NOW]);
  const s = await q(`SELECT thread_reply_finish($1,$2,$3,$4,$5) AS r`, [alice, T1, M(2), JSON.stringify({ text: '', intent: 'fyi', used: [] }), NOW]);
  assert.equal(s.reply, null);
  assert.equal((await q(`SELECT thread_reply_begin($1,$2,$3,75,$4) AS r`, [bob, T1, M(1), NOW])).outcome, 'not_found');
});

test('get and list; legacy entry is a one-message thread and is adopted on send', async () => {
  const g = await q(`SELECT thread_get($1,$2,$3,'UTC',100,NULL) AS r`, [alice, T1, TYPES]);
  assert.deepEqual(g.messages.map((m: any) => [m.position, m.role]), [[1, 'person'], [2, 'person'], [3, 'retro']]);
  assert.equal((await q(`SELECT thread_get($1,$2,$3,'UTC',100,NULL) AS r`, [bob, T1, TYPES])).outcome, 'not_found');
  const old = (await db.query<{ id: string }>(`INSERT INTO raw_content (user_id, content_type, content, created_at, metadata) VALUES ($1,'journal_entry','an old entry','2026-10-01T09:00:00Z','{"client_entry_id":"30000000-0000-4000-8000-000000000001"}') RETURNING id`, [alice])).rows[0]!.id;
  await db.query(`INSERT INTO raw_content (user_id, content_type, content, created_at) VALUES ($1,'conversation','an old entry','2026-10-01T09:00:02Z')`, [alice]);
  const l = await q(`SELECT threads_list($1,$2,'UTC',50,NULL,NULL) AS r`, [alice, TYPES]);
  assert.deepEqual(l.threads.map((t: any) => [t.id, t.legacy, Number(t.messages)]), [[T1, false, 3], [old, true, 1]], 'the twin is not listed');
  const page2 = await q(`SELECT threads_list($1,$2,'UTC',50,$3,$4) AS r`, [alice, TYPES, l.threads[0].at_us, l.threads[0].id]);
  assert.deepEqual(page2.threads.map((t: any) => t.id), [old]);
  assert.equal((await q(`SELECT thread_get($1,$2,$3,'UTC',100,NULL) AS r`, [alice, old, TYPES])).messages.length, 1);
  const s = await send(alice, old, M(3), 'more on that', 1);
  assert.equal(s.outcome, 'created'); assert.equal(s.message.position, 2);
  const l2 = await q(`SELECT threads_list($1,$2,'UTC',50,NULL,NULL) AS r`, [alice, TYPES]);
  assert.equal(l2.threads.length, 2);
  assert.equal(await q(`SELECT thread_rename($1,$2,$3,'Old thing','person',$4) AS r`, [alice, old, TYPES, NOW]), true);
  assert.equal(await q(`SELECT thread_rename($1,$2,$3,'Auto title','auto',$4) AS r`, [alice, old, TYPES, NOW]), false);
});

test('forgetting an entry takes its message and its reply; deleting a thread refuses late sends', async () => {
  const raw = (await db.query<{ id: string }>(`SELECT raw_content_id AS id FROM journal_messages WHERE id = $1`, [M(1)])).rows[0]!.id;
  await db.query(`DELETE FROM raw_content WHERE id = $1`, [raw]);
  const g = await q(`SELECT thread_get($1,$2,$3,'UTC',100,NULL) AS r`, [alice, T1, TYPES]);
  assert.deepEqual(g.messages.map((m: any) => m.position), [2]);
  const d = await q(`SELECT thread_delete_begin($1,$2,$3,$4) AS r`, [alice, T1, TYPES, NOW]);
  assert.equal(d.outcome, 'deleting'); assert.equal(d.entries.length, 1);
  assert.equal(await q(`SELECT thread_delete_finish($1,$2) AS r`, [alice, T1]), false);
  assert.equal((await send(alice, T1, M(4), 'late', 3)).outcome, 'deleted');
  await db.query(`DELETE FROM raw_content WHERE id = $1`, [d.entries[0]]);
  assert.equal(await q(`SELECT thread_delete_finish($1,$2) AS r`, [alice, T1]), true);
  assert.equal((await q(`SELECT thread_get($1,$2,$3,'UTC',100,NULL) AS r`, [alice, T1, TYPES])).outcome, 'not_found');
  assert.equal((await q(`SELECT thread_delete_begin($1,$2,$3,$4) AS r`, [alice, T1, TYPES, NOW])).outcome, 'deleted');
});

const tail = (user: string, message: string, n = 3) => q(`SELECT journal_tail($1,$2,$3) AS r`, [user, message, n]);
const sendWithBreak = (user: string, thread: string, id: string, text: string, seq: number, brk: unknown, now = NOW) =>
  q(`SELECT thread_send($1,$2,$3,'journal_entry',$4,$5,$6,NULL,'UTC',$5,$7,'journal',NULL,$8,$9) AS r`, [user, thread, id, text, now, text, seq, TYPES, brk === null ? null : JSON.stringify(brk)]);

test('change 36: a new thread records why and when it began; numbers only', async () => {
  const carol = await insertUser(db);
  const T = '10000000-0000-4000-8000-0000000000c1';
  const first = await sendWithBreak(carol, T, '20000000-0000-4000-8000-0000000000c1', 'morning words', 1,
    { reason: 'topic', detail: { gapSeconds: 120, distance: 0.61, judge: 'new', rule: 'judge' } }, '2026-11-14T08:00:00.000Z');
  assert.equal(first.outcome, 'created');
  const row = (await db.query<{ break_reason: string; broke_at: Date; break_detail: Record<string, unknown> }>(`SELECT break_reason, broke_at, break_detail FROM journal_threads WHERE id = $1`, [T])).rows[0]!;
  assert.equal(row.break_reason, 'topic');
  assert.equal(new Date(row.broke_at).toISOString(), '2026-11-14T08:00:00.000Z', 'the person\'s moment on the first message');
  assert.deepEqual(row.break_detail, { gapSeconds: 120, distance: 0.61, judge: 'new', rule: 'judge' });
  // A second message never rewrites how the thread began.
  await sendWithBreak(carol, T, '20000000-0000-4000-8000-0000000000c2', 'more', 2, { reason: 'gap', detail: {} }, '2026-11-14T08:01:00.000Z');
  assert.equal((await db.query<{ break_reason: string }>(`SELECT break_reason FROM journal_threads WHERE id = $1`, [T])).rows[0]!.break_reason, 'topic');
  // No break given: a thread made by a named send is 'manual'; an unknown reason is not stored.
  const T2 = '10000000-0000-4000-8000-0000000000c2';
  await sendWithBreak(carol, T2, '20000000-0000-4000-8000-0000000000c3', 'side list thread', 1, { reason: 'made-up' });
  assert.equal((await db.query<{ break_reason: string }>(`SELECT break_reason FROM journal_threads WHERE id = $1`, [T2])).rows[0]!.break_reason, 'manual');
  // thread_get and threads_list carry the reason and the moment.
  const g = await q(`SELECT thread_get($1,$2,$3,'UTC',100,NULL) AS r`, [carol, T, TYPES]);
  assert.equal(g.thread.break_reason, 'topic');
  const l = await q(`SELECT threads_list($1,$2,'UTC',50,NULL,NULL) AS r`, [carol, TYPES]);
  assert.deepEqual(l.threads.map((t: any) => t.break_reason).sort(), ['manual', 'topic']);
  // The detail must be an object.
  await assert.rejects(db.query(`UPDATE journal_threads SET break_detail = '[]'::jsonb WHERE id = $1`, [T]));
});

test('change 36: journal_tail reads the latest thread, its last moment and the person\'s recent words; a replay finds its thread', async () => {
  const dan = await insertUser(db);
  assert.deepEqual(await tail(dan, '20000000-0000-4000-8000-0000000000d9'), { existing: null, tail: null });
  const TA = '10000000-0000-4000-8000-0000000000d1';
  const TB = '10000000-0000-4000-8000-0000000000d2';
  const D = (n: number) => `20000000-0000-4000-8000-0000000000d${n}`;
  await sendWithBreak(dan, TA, D(1), 'a1', 1, { reason: 'first' }, '2026-11-14T08:00:00.000Z');
  await sendWithBreak(dan, TB, D(2), 'b1', 1, { reason: 'gap' }, '2026-11-14T09:00:00.000Z');
  for (const [i, text] of ['b2', 'b3', 'b4'].entries()) await sendWithBreak(dan, TB, D(3 + i), text, 2 + i, null, `2026-11-14T09:0${1 + i}:00.000Z`);
  // A reply is in the thread but is not the person's words.
  await q(`SELECT thread_reply_begin($1,$2,$3,75,$4) AS r`, [dan, TB, D(5), '2026-11-14T09:04:00.000Z']);
  await q(`SELECT thread_reply_finish($1,$2,$3,$4,$5) AS r`, [dan, TB, D(5), JSON.stringify({ text: 'Retro says this.', intent: 'chat', used: [] }), '2026-11-14T09:04:00.000Z']);
  const t = await tail(dan, D(9));
  assert.equal(t.existing, null);
  assert.equal(t.tail.thread_id, TB);
  assert.deepEqual(t.tail.recent, ['b2', 'b3', 'b4'], 'the person\'s last three, oldest first; never Retro\'s words');
  assert.equal(new Date(t.tail.last_at).toISOString(), '2026-11-14T09:03:00.000Z', 'the person\'s last moment, not the reply\'s');
  assert.deepEqual((await tail(dan, D(1))).existing, { thread_id: TA }, 'a replay of an older message finds its own thread');
  // Someone else's message id is not "existing" for me.
  assert.equal((await tail(bob, D(1))).existing, null);
});

test('BR1: thread_context gives the brain each turn with whose words it is, before the message being answered', async () => {
  const erin = await insertUser(db);
  const T = '10000000-0000-4000-8000-0000000000e1';
  const E = (n: number) => `20000000-0000-4000-8000-0000000000e${n}`;
  await sendWithBreak(erin, T, E(1), 'I slept badly', 1, { reason: 'first' });
  await q(`SELECT thread_reply_begin($1,$2,$3,75,$4) AS r`, [erin, T, E(1), NOW]);
  await q(`SELECT thread_reply_finish($1,$2,$3,$4,$5) AS r`, [erin, T, E(1), JSON.stringify({ text: 'Was it the late coffee?', intent: 'question', used: [] }), NOW]);
  await sendWithBreak(erin, T, E(2), 'no, the neighbours', 2, null);
  const began = await q(`SELECT thread_reply_begin($1,$2,$3,75,$4) AS r`, [erin, T, E(2), NOW]);
  assert.equal(began.position, 3, 'reply_begin says where the message sits');
  const c = await q(`SELECT thread_context($1,$2,$3,50) AS r`, [erin, T, began.position]);
  assert.deepEqual(c.turns.map((x: any) => [x.position, x.role, x.text]), [[1, 'person', 'I slept badly'], [2, 'retro', 'Was it the late coffee?']]);
  assert.equal((await q(`SELECT thread_context($1,$2,NULL,1) AS r`, [erin, T])).turns.length, 1, 'newest within the limit');
  assert.deepEqual(await q(`SELECT thread_context($1,$2,NULL,50) AS r`, [bob, T]), { outcome: 'not_found' }, 'never another person\'s thread');
  // Retro's words never become a raw_content row (the brain reads that table as the person's evidence).
  assert.equal((await db.query(`SELECT 1 FROM raw_content WHERE user_id = $1 AND content = 'Was it the late coffee?'`, [erin])).rows.length, 0);
});

test('review fixes: break_detail keeps numbers and known words only; a new thread can\'t take an entry\'s id; thread_context names the entry', async () => {
  const fay = await insertUser(db);
  const T = '10000000-0000-4000-8000-0000000000f1';
  await sendWithBreak(fay, T, '20000000-0000-4000-8000-0000000000f1', 'first words', 1,
    { reason: 'topic', detail: { gapSeconds: 60, distance: 0.7, judge: 'new', rule: 'judge', text: 'leaked words', distanceText: '0.7', judgeNote: 'x' } });
  const d = (await db.query<{ break_detail: unknown }>(`SELECT break_detail FROM journal_threads WHERE id = $1`, [T])).rows[0]!.break_detail;
  assert.deepEqual(d, { gapSeconds: 60, distance: 0.7, judge: 'new', rule: 'judge' });
  const bad = '10000000-0000-4000-8000-0000000000f2';
  await sendWithBreak(fay, bad, '20000000-0000-4000-8000-0000000000f2', 'x', 1, { reason: 'topic', detail: { gapSeconds: 'sixty', judge: 'maybe', rule: 'made-up' } });
  assert.deepEqual((await db.query<{ break_detail: unknown }>(`SELECT break_detail FROM journal_threads WHERE id = $1`, [bad])).rows[0]!.break_detail, {});
  // Someone else's older entry id can't become my thread (L6), and nothing is stored for me.
  const theirs = (await db.query<{ id: string }>(`INSERT INTO raw_content (user_id, content_type, content) VALUES ($1, 'journal_entry', 'bob old') RETURNING id`, [bob])).rows[0]!.id;
  const before = (await db.query(`SELECT 1 FROM raw_content WHERE user_id = $1`, [fay])).rows.length;
  assert.equal((await sendWithBreak(fay, theirs, '20000000-0000-4000-8000-0000000000f3', 'squat', 1, null)).outcome, 'not_found');
  assert.equal((await db.query(`SELECT 1 FROM raw_content WHERE user_id = $1`, [fay])).rows.length, before);
  assert.equal((await db.query(`SELECT 1 FROM journal_threads WHERE id = $1`, [theirs])).rows.length, 0);
  // thread_context: a person's turn carries its entry id (H1).
  const c = await q(`SELECT thread_context($1,$2,NULL,10) AS r`, [fay, T]);
  const entry = (await db.query<{ raw_content_id: string }>(`SELECT raw_content_id FROM journal_messages WHERE id = '20000000-0000-4000-8000-0000000000f1'`)).rows[0]!.raw_content_id;
  assert.equal(c.turns[0].entry_id, entry);
  // A plain user_id index for the users cascade (L4).
  assert.equal((await db.query(`SELECT 1 FROM pg_indexes WHERE indexname = 'idx_journal_threads_user'`)).rows.length, 1);
});

test('H1: forgetting an entry removes a later reply that cited it by entry id', async () => {
  const gus = await insertUser(db);
  const T = '10000000-0000-4000-8000-0000000000a7';
  const G = (n: number) => `20000000-0000-4000-8000-0000000000a${n}`;
  await sendWithBreak(gus, T, G(1), 'M1: the thing I regret', 1, { reason: 'first' });
  await sendWithBreak(gus, T, G(2), 'M2: anyway', 2, null);
  const e1 = (await db.query<{ raw_content_id: string }>(`SELECT raw_content_id FROM journal_messages WHERE id = $1`, [G(1)])).rows[0]!.raw_content_id;
  await q(`SELECT thread_reply_begin($1,$2,$3,75,$4) AS r`, [gus, T, G(2), NOW]);
  await q(`SELECT thread_reply_finish($1,$2,$3,$4,$5) AS r`, [gus, T, G(2), JSON.stringify({ text: 'You said you regret the thing.', intent: 'chat', used: [{ kind: 'entry', id: e1 }] }), NOW]);
  await db.query(`DELETE FROM raw_content WHERE id = $1`, [e1]); // the brain's forget
  assert.equal(await q(`SELECT journal_replies_forget($1,$2) AS r`, [gus, e1]), 1);
  const g = await q(`SELECT thread_get($1,$2,$3,'UTC',100,NULL) AS r`, [gus, T, TYPES]);
  assert.deepEqual(g.messages.map((m: any) => [m.role, m.reply_state ?? null]), [['person', 'silent']], 'R2 is gone and M2 reads as answered with silence');
});

test('H1b: a reply citing an entry forgotten (or tombstoned) while it was written is stored as silent; a turn citation too; a live one is stored', async () => {
  const hal = await insertUser(db);
  const T = '11000000-0000-4000-8000-000000000001';
  const H = (n: number) => `21000000-0000-4000-8000-00000000000${n}`;
  await sendWithBreak(hal, T, H(1), 'M1: I shouldn\'t have written that', 1, { reason: 'first' });
  for (let n = 2; n <= 6; n++) await sendWithBreak(hal, T, H(n), `M${n}`, n, null);
  const entry = async (n: number) => (await db.query<{ raw_content_id: string }>(`SELECT raw_content_id FROM journal_messages WHERE id = $1`, [H(n)])).rows[0]!.raw_content_id;
  const e1 = await entry(1), e3 = await entry(3);
  const finish = async (n: number, used: unknown[]) => {
    await q(`SELECT thread_reply_begin($1,$2,$3,75,$4) AS r`, [hal, T, H(n), NOW]);
    return q(`SELECT thread_reply_finish($1,$2,$3,$4,$5) AS r`, [hal, T, H(n), JSON.stringify({ text: 'You said M1.', intent: 'chat', used }), NOW]);
  };
  // M3's entry is tombstoned (the door's first step) but the brain hasn't deleted the row yet.
  await db.query(`INSERT INTO entry_tombstones (user_id, entry_id) VALUES ($1, $2)`, [hal, e3]);
  assert.equal((await finish(4, [{ kind: 'entry', id: e3 }])).reply, null, 'tombstoned: silent');
  // M1 deleted while the reply to M2 was being written (journal_replies_forget already found nothing).
  await db.query(`DELETE FROM raw_content WHERE id = $1`, [e1]);
  assert.equal(await q(`SELECT journal_replies_forget($1,$2) AS r`, [hal, e1]), 0);
  assert.equal((await finish(2, [{ kind: 'entry', id: e1.toUpperCase() }])).reply, null, 'deleted: silent');
  assert.equal((await finish(5, [{ kind: 'turn', id: '2026-11-14T09:00:00.000Z' }])).reply, null, 'a turn citation no forget can match: silent');
  const kept = await finish(6, [{ kind: 'entry', id: await entry(5) }, { kind: 'fact', id: 'f1' }]);
  assert.equal(kept.reply.text, 'You said M1.', 'a live citation is stored');
  const g = await q(`SELECT thread_get($1,$2,$3,'UTC',100,NULL) AS r`, [hal, T, TYPES]);
  assert.equal(g.messages.filter((m: any) => m.role === 'retro').length, 1);
  assert.deepEqual(g.messages.filter((m: any) => [H(2), H(4), H(5)].includes(m.id)).map((m: any) => m.reply_state), ['silent', 'silent', 'silent']);
  // Someone else's live entry is not mine to cite.
  const theirs = (await db.query<{ id: string }>(`INSERT INTO raw_content (user_id, content_type, content) VALUES ($1, 'journal_entry', 'bob words') RETURNING id`, [bob])).rows[0]!.id;
  await sendWithBreak(hal, T, H(7), 'M7', 7, null);
  await q(`SELECT thread_reply_begin($1,$2,$3,75,$4) AS r`, [hal, T, H(7), NOW]);
  assert.equal((await q(`SELECT thread_reply_finish($1,$2,$3,$4,$5) AS r`, [hal, T, H(7), JSON.stringify({ text: 'x', intent: 'chat', used: [{ kind: 'entry', id: theirs }] }), NOW])).reply, null);
});

test('H2: a reply citing a fact, answer or pattern the brain\'s forget deleted is stored as silent; live claims are stored', async () => {
  const kim = await insertUser(db);
  // The brain's claim tables, as far as the check reads them (owned by brain migrations 111, 121 and earlier).
  await db.exec(`CREATE TABLE IF NOT EXISTS assertions (id UUID PRIMARY KEY, user_id UUID NOT NULL);
                 CREATE TABLE IF NOT EXISTS question_answers (id UUID PRIMARY KEY, user_id UUID NOT NULL);
                 CREATE TABLE IF NOT EXISTS behavior_patterns (id UUID PRIMARY KEY, user_id UUID NOT NULL)`);
  const live = { fact: '40000000-0000-4000-8000-000000000001', answer: '40000000-0000-4000-8000-000000000002', pattern: '40000000-0000-4000-8000-000000000003' };
  await db.query(`INSERT INTO assertions VALUES ($1, $2)`, [live.fact, kim]);
  await db.query(`INSERT INTO question_answers VALUES ($1, $2)`, [live.answer, kim]);
  await db.query(`INSERT INTO behavior_patterns VALUES ($1, $2)`, [live.pattern, kim]);
  const theirsFact = '40000000-0000-4000-8000-000000000009';
  await db.query(`INSERT INTO assertions VALUES ($1, $2)`, [theirsFact, bob]);
  const T = '13000000-0000-4000-8000-000000000001';
  const K = (n: number) => `23000000-0000-4000-8000-00000000000${n}`;
  await sendWithBreak(kim, T, K(1), 'M1', 1, { reason: 'first' });
  for (let n = 2; n <= 6; n++) await sendWithBreak(kim, T, K(n), `M${n}`, n, null);
  const finish = async (n: number, used: unknown[]) => {
    await q(`SELECT thread_reply_begin($1,$2,$3,75,$4) AS r`, [kim, T, K(n), NOW]);
    return (await q(`SELECT thread_reply_finish($1,$2,$3,$4,$5) AS r`, [kim, T, K(n), JSON.stringify({ text: 'You feel bad about Sam.', intent: 'chat', used }), NOW])).reply;
  };
  const gone = '40000000-0000-4000-8000-0000000000ff';
  assert.equal(await finish(1, [{ kind: 'fact', id: gone }]), null, 'a deleted fact: silent');
  assert.equal(await finish(2, [{ kind: 'answer', id: gone }]), null, 'a deleted answer: silent');
  assert.equal(await finish(3, [{ kind: 'pattern', id: gone }]), null, 'a deleted pattern: silent');
  assert.equal(await finish(4, [{ kind: 'fact', id: theirsFact }]), null, 'someone else\'s fact is not mine to cite');
  assert.equal((await finish(5, [{ kind: 'fact', id: live.fact.toUpperCase() }, { kind: 'answer', id: live.answer }, { kind: 'pattern', id: live.pattern }])).text, 'You feel bad about Sam.');
  // A fact the forget deletes after the reply was stored: brain 160's forget_entry sweeps journal_messages by
  // every id it deletes (retrospect-agent tests/forget-entry.test.ts "H2"); journal_replies_forget repeats the entry part.
  await db.exec(`DROP TABLE assertions; DROP TABLE question_answers; DROP TABLE behavior_patterns`);
  assert.equal((await finish(6, [{ kind: 'fact', id: gone }])).text, 'You feel bad about Sam.', 'where the brain\'s tables are absent the claim check is skipped, never an error');
});

test('H3: a saved link that is gone, an unknown kind or a citation with no kind is stored as silent; a live link is stored', async () => {
  const lia = await insertUser(db);
  await db.exec(`CREATE TABLE IF NOT EXISTS reference_items (id UUID PRIMARY KEY, user_id UUID NOT NULL)`);
  const link = '41000000-0000-4000-8000-000000000001';
  await db.query(`INSERT INTO reference_items VALUES ($1, $2)`, [link, lia]);
  const T = '14000000-0000-4000-8000-000000000001';
  const L = (n: number) => `24000000-0000-4000-8000-00000000000${n}`;
  await sendWithBreak(lia, T, L(1), 'M1', 1, { reason: 'first' });
  for (let n = 2; n <= 5; n++) await sendWithBreak(lia, T, L(n), `M${n}`, n, null);
  const finish = async (n: number, used: unknown[]) => {
    await q(`SELECT thread_reply_begin($1,$2,$3,75,$4) AS r`, [lia, T, L(n), NOW]);
    return (await q(`SELECT thread_reply_finish($1,$2,$3,$4,$5) AS r`, [lia, T, L(n), JSON.stringify({ text: 'You saved IVF clinics compared.', intent: 'chat', used }), NOW])).reply;
  };
  assert.equal(await finish(1, [{ kind: 'saved', id: '41000000-0000-4000-8000-0000000000ff' }]), null, 'a deleted saved link');
  assert.equal(await finish(2, [{ kind: 'some_new_kind', id: link }]), null, 'an unknown kind fails closed');
  assert.equal(await finish(3, [{ id: link }]), null, 'no kind fails closed');
  assert.equal((await finish(4, [{ kind: 'saved', id: link }])).text, 'You saved IVF clinics compared.', 'a live link is stored');
  await db.exec(`DROP TABLE reference_items`);
});

test('L14: journal_replies_forget takes forget_entry\'s per-person lock first', () => {
  const body = migration.slice(migration.indexOf('CREATE OR REPLACE FUNCTION journal_replies_forget('));
  const lock = body.indexOf(`pg_advisory_xact_lock(hashtextextended('forget_entry:' || p_user::text, 0))`);
  assert.ok(lock > 0 && lock < body.indexOf('DELETE FROM journal_messages'), 'the lock comes before the sweep');
});

test('review 5: a used that isn\'t a list is stored silent; thread_delete_finish takes the forget lock before the thread lock', async () => {
  const max = await insertUser(db);
  const T = '15000000-0000-4000-8000-000000000001';
  const X = (n: number) => `25000000-0000-4000-8000-00000000000${n}`;
  await sendWithBreak(max, T, X(1), 'M1', 1, { reason: 'first' });
  await q(`SELECT thread_reply_begin($1,$2,$3,75,$4) AS r`, [max, T, X(1), NOW]);
  const r = await q(`SELECT thread_reply_finish($1,$2,$3,$4,$5) AS r`, [max, T, X(1), JSON.stringify({ text: 'Something.', intent: 'chat', used: { kind: 'fact', id: 'f' } }), NOW]);
  assert.equal(r.reply, null);
  const body = migration.slice(migration.indexOf('CREATE OR REPLACE FUNCTION thread_delete_finish('));
  const forgetLock = body.indexOf(`hashtextextended('forget_entry:' || p_user::text, 0)`);
  const threadLock = body.indexOf(`hashtext('journal_thread')`);
  assert.ok(forgetLock > 0 && forgetLock < threadLock && threadLock < body.indexOf('DELETE FROM journal_messages'), 'forget lock, then thread lock, then the sweep');
});

test('L9: journal_replies_forget returns how many replies it deleted', async () => {
  const ida = await insertUser(db);
  const T = '12000000-0000-4000-8000-000000000001';
  const I = (n: number) => `22000000-0000-4000-8000-00000000000${n}`;
  await sendWithBreak(ida, T, I(1), 'M1', 1, { reason: 'first' });
  await sendWithBreak(ida, T, I(2), 'M2', 2, null);
  await sendWithBreak(ida, T, I(3), 'M3', 3, null);
  const e1 = (await db.query<{ raw_content_id: string }>(`SELECT raw_content_id FROM journal_messages WHERE id = $1`, [I(1)])).rows[0]!.raw_content_id;
  for (const n of [2, 3]) {
    await q(`SELECT thread_reply_begin($1,$2,$3,75,$4) AS r`, [ida, T, I(n), NOW]);
    await q(`SELECT thread_reply_finish($1,$2,$3,$4,$5) AS r`, [ida, T, I(n), JSON.stringify({ text: `R${n}`, intent: 'chat', used: [{ kind: 'entry', id: e1 }] }), NOW]);
  }
  await db.query(`DELETE FROM raw_content WHERE id = $1`, [e1]);
  assert.equal(await q(`SELECT journal_replies_forget($1,$2) AS r`, [ida, e1]), 2);
  assert.equal(await q(`SELECT journal_replies_forget($1,$2) AS r`, [ida, e1]), 0, 'a repeat deletes nothing');
});

test('L8: thread_spend_since sums the brain\'s three sources in the database, past any row limit; a missing table counts 0', async () => {
  const jo = await insertUser(db);
  const since = '2026-11-13T10:00:00.000Z';
  assert.equal(Number(await q(`SELECT thread_spend_since($1,$2) AS r`, [jo, since])), 0, 'none of the brain\'s tables here yet');
  await createAgentSpendLedger(db);
  await db.exec(`CREATE TABLE IF NOT EXISTS pipeline_run_traces (id SERIAL PRIMARY KEY, user_id UUID, kind TEXT, started_at TIMESTAMPTZ, cost_breakdown JSONB);
                 CREATE TABLE IF NOT EXISTS question_research_log (id SERIAL PRIMARY KEY, user_id UUID, researched_at TIMESTAMPTZ, cost_usd NUMERIC)`);
  await db.query(`INSERT INTO spend_ledger (user_id, at, kind, usd) SELECT $1, '2026-11-14T09:00:00Z', 'thread_break', 0.01 FROM generate_series(1, 1500)`, [jo]);
  await db.query(`INSERT INTO spend_ledger (user_id, at, kind, usd) VALUES ($1, '2026-11-12T09:00:00Z', 'conversation', 100), ($2, '2026-11-14T09:00:00Z', 'conversation', 100)`, [jo, bob]);
  await db.query(`INSERT INTO pipeline_run_traces (user_id, kind, started_at, cost_breakdown) VALUES ($1, 'ingest', '2026-11-14T09:00:00Z', '{"est_usd": 2.5}'), ($1, 'ingest', '2026-11-14T09:00:00Z', '{"est_usd": "words"}'), ($1, 'ingest', '2026-11-14T09:00:00Z', NULL)`, [jo]);
  await db.query(`INSERT INTO question_research_log (user_id, researched_at, cost_usd) VALUES ($1, '2026-11-14T09:00:00Z', 0.5)`, [jo]);
  assert.equal(Number(await q(`SELECT thread_spend_since($1,$2) AS r`, [jo, since])), 18, '1500 x 0.01 + 2.5 + 0.5; the old line and another person\'s are not counted');
  // The gate reads that sum: under the cap yes, at or over it no, a failed read no.
  const rpc = pgliteRpc(db);
  const client = { rpc: (fn: string, args: Record<string, unknown>) => asServiceRole(db, async () => rpc.rpc(fn, args)), from: () => ({ insert: async () => ({ data: null, error: null }) }) } as unknown as LedgerDbClient;
  const nowIso = '2026-11-14T10:00:00.000Z';
  assert.equal(await supabaseSpendGate(client, 20).allowed(jo, nowIso), true);
  assert.equal(await supabaseSpendGate(client, 18).allowed(jo, nowIso), false);
  const broken = { rpc: async () => ({ data: null, error: { code: '42883' } }), from: client.from } as unknown as LedgerDbClient;
  assert.equal(await supabaseSpendGate(broken, 20).allowed(jo, nowIso), false, 'fails closed');
});

test('the new functions are closed to anon and authenticated', async () => {
  for (const role of ['anon', 'authenticated']) {
    await db.exec(`SET ROLE ${role}`);
    try {
      await assert.rejects(db.query(`SELECT journal_tail($1,$2,3)`, [bob, M(1)]), /permission denied/);
      await assert.rejects(db.query(`SELECT thread_context($1,$2,NULL,5)`, [bob, T1]), /permission denied/);
      await assert.rejects(db.query(`SELECT thread_break_detail($1::jsonb)`, ['{"gapSeconds":1}']), /permission denied/);
      await assert.rejects(db.query(`SELECT thread_spend_since($1,$2)`, [bob, NOW]), /permission denied/);
      await assert.rejects(db.query(`SELECT journal_replies_forget($1,$2)`, [bob, M(1)]), /permission denied/);
      await assert.rejects(db.query(`SELECT thread_reply_finish($1,$2,$3,'{}'::jsonb,$4)`, [bob, T1, M(1), NOW]), /permission denied/);
    } finally {
      await db.exec('RESET ROLE');
    }
  }
});

test('only the functions reach the tables; deleting the person deletes everything', async () => {
  await assert.rejects(asServiceRole(db, () => db.query(`SELECT * FROM journal_messages`)));
  await db.query(`DELETE FROM users WHERE id = $1`, [alice]);
  assert.equal((await db.query(`SELECT 1 FROM journal_threads WHERE user_id = $1`, [alice])).rows.length, 0);
  assert.equal((await db.query(`SELECT 1 FROM journal_messages WHERE user_id = $1`, [alice])).rows.length, 0);
  assert.ok((await db.query(`SELECT 1 FROM journal_messages`)).rows.length > 0, 'other people\'s rows stay');
});

test('PR #407 review: a reply saved later in an older thread does not move the tail; thread_send refuses a tail that moved', async () => {
  const eve = await insertUser(db);
  const X = '10000000-0000-4000-8000-0000000007a1'; const Y = '10000000-0000-4000-8000-0000000007a2';
  const E = (n: number) => `20000000-0000-4000-8000-0000000007b${n}`;
  await sendWithBreak(eve, X, E(1), 'x1', 1, { reason: 'first' }, '2026-11-14T08:00:00.000Z');
  await sendWithBreak(eve, Y, E(2), 'y1', 1, { reason: 'topic' }, '2026-11-14T08:00:05.000Z');
  await q(`SELECT thread_reply_begin($1,$2,$3,75,$4) AS r`, [eve, X, E(1), '2026-11-14T08:00:01.000Z']);
  await q(`SELECT thread_reply_finish($1,$2,$3,$4,$5) AS r`, [eve, X, E(1), JSON.stringify({ text: 'Late reply.', intent: 'chat', used: [] }), '2026-11-14T08:03:00.000Z']);
  const t = await tail(eve, E(9));
  assert.equal(t.tail.thread_id, Y);
  assert.equal(new Date(t.tail.last_at).toISOString(), '2026-11-14T08:00:05.000Z');
  const expecting = (thread: string, id: string, expected: string | null) =>
    q(`SELECT thread_send($1,$2,$3,'journal_entry','late',$4,'late',NULL,'UTC',$4,2,'journal',NULL,$5,NULL,$6) AS r`, [eve, thread, id, '2026-11-14T08:04:00.000Z', TYPES, JSON.stringify({ expected })]);
  assert.deepEqual(await expecting(X, E(3), X), { outcome: 'tail_moved' });
  assert.equal((await db.query(`SELECT 1 FROM raw_content WHERE user_id = $1`, [eve])).rows.length, 2, 'nothing stored for the refused send');
  assert.equal((await expecting(Y, E(3), Y)).outcome, 'created');
  assert.equal((await expecting(Y, E(3), X)).outcome, 'replayed', 'a replay is answered whatever the tail did since');
});
