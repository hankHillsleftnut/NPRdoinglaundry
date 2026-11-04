/**
 * Migration 031 (conversation_sends), on a database built the way staging is:
 * it applies after 001-029; nothing but service_role's functions reach the
 * table; deleting the person deletes their rows; rows older than 48 hours are
 * pruned by `conversation_send_begin`.
 */
import assert from 'node:assert/strict';
import test, { before } from 'node:test';
import { asServiceRole, freshDatabase, insertUser, type PGlite } from './support/database.js';

let db: PGlite;
let alice: string;
let bob: string;
const KEY = '00000000-0000-4000-8000-000000000a01';
const NOW = '2026-10-21T15:40:00.000Z';

before(async () => {
  db = await freshDatabase();
  alice = await insertUser(db);
  bob = await insertUser(db);
});

const begin = (user: string, key: string, hash: string, now = NOW) =>
  asServiceRole(db, async () => (await db.query<{ r: Record<string, unknown> }>(`SELECT conversation_send_begin($1, $2, $3, $4) AS r`, [user, key, hash, now])).rows[0]!.r);

async function asRole<T>(role: string, fn: () => Promise<T>): Promise<T> {
  await db.exec(`SET ROLE ${role}`);
  try {
    return await fn();
  } finally {
    await db.exec('RESET ROLE');
  }
}

test('031 applies: the table and the three functions exist, with RLS on', async () => {
  const t = await db.query<{ relrowsecurity: boolean }>(`SELECT relrowsecurity FROM pg_class WHERE relname = 'conversation_sends'`);
  assert.equal(t.rows[0]?.relrowsecurity, true);
  const f = await db.query<{ proname: string }>(`SELECT proname FROM pg_proc WHERE proname LIKE 'conversation_send_%' ORDER BY 1`);
  assert.deepEqual(f.rows.map((r) => r.proname), ['conversation_send_begin', 'conversation_send_finish', 'conversation_send_forget_attempt']);
});

test('anon and authenticated can neither read the table nor run the functions', async () => {
  for (const role of ['anon', 'authenticated']) {
    await assert.rejects(asRole(role, () => db.query('SELECT * FROM conversation_sends')), /permission denied/);
    await assert.rejects(asRole(role, () => db.query(`SELECT conversation_send_begin($1, $2, 'h', now())`, [alice, KEY])), /permission denied/);
    await assert.rejects(asRole(role, () => db.query(`SELECT conversation_send_finish($1, $2, '{}'::jsonb, now())`, [alice, KEY])), /permission denied/);
    await assert.rejects(asRole(role, () => db.query(`SELECT conversation_send_forget_attempt($1, $2)`, [alice, KEY])), /permission denied/);
  }
  // service_role reaches it only through the functions.
  await assert.rejects(asRole('service_role', () => db.query('SELECT * FROM conversation_sends')), /permission denied/);
});

test('begin, finish and forget: the states a send moves through', async () => {
  assert.deepEqual(await begin(alice, KEY, 'h1'), { outcome: 'new' });
  assert.deepEqual(await begin(alice, KEY, 'h2'), { outcome: 'mismatch' });
  const pending = await begin(alice, KEY, 'h1', '2026-10-21T15:40:20.000Z');
  assert.equal(pending.outcome, 'pending');
  assert.equal(pending.age_seconds, 20);
  const finished = await asServiceRole(db, async () => (await db.query<{ ok: boolean }>(`SELECT conversation_send_finish($1, $2, $3::jsonb, $4) AS ok`, [alice, KEY, JSON.stringify({ text: 'hi', intent: 'chat', used: [] }), NOW])).rows[0]!.ok);
  assert.equal(finished, true);
  assert.deepEqual(await begin(alice, KEY, 'h1'), { outcome: 'done', reply: { text: 'hi', intent: 'chat', used: [] } });
  // A done row is never forgotten; Bob's key is his own.
  const forgot = await asServiceRole(db, async () => (await db.query<{ ok: boolean }>(`SELECT conversation_send_forget_attempt($1, $2) AS ok`, [alice, KEY])).rows[0]!.ok);
  assert.equal(forgot, false);
  assert.deepEqual(await begin(bob, KEY, 'h1'), { outcome: 'new' });
  const bobForgot = await asServiceRole(db, async () => (await db.query<{ ok: boolean }>(`SELECT conversation_send_forget_attempt($1, $2) AS ok`, [bob, KEY])).rows[0]!.ok);
  assert.equal(bobForgot, true);
  assert.deepEqual(await begin(bob, KEY, 'other-hash'), { outcome: 'new' }, 'a forgotten attempt leaves nothing behind');
});

test('a person who does not exist is no_user, not a row', async () => {
  assert.deepEqual(await begin('99999999-9999-4999-8999-999999999999', KEY, 'h'), { outcome: 'no_user' });
});

test('begin prunes rows older than 48 hours', async () => {
  const old = '00000000-0000-4000-8000-000000000a09';
  await begin(alice, old, 'h', '2026-10-10T00:00:00.000Z');
  assert.equal((await db.query('SELECT 1 FROM conversation_sends WHERE client_turn_id = $1', [old])).rows.length, 1);
  await begin(alice, '00000000-0000-4000-8000-000000000a0a', 'h', NOW);
  assert.equal((await db.query('SELECT 1 FROM conversation_sends WHERE client_turn_id = $1', [old])).rows.length, 0, 'pruned');
  assert.equal((await db.query('SELECT 1 FROM conversation_sends WHERE client_turn_id = $1', [KEY])).rows.length >= 1, true, 'recent rows stay');
});

test('deleting the person deletes their rows (and only theirs)', async () => {
  await begin(bob, '00000000-0000-4000-8000-000000000a0b', 'h');
  await db.query('DELETE FROM users WHERE id = $1', [bob]);
  const left = (await db.query<{ user_id: string }>('SELECT DISTINCT user_id FROM conversation_sends')).rows.map((r) => r.user_id);
  assert.equal(left.includes(bob), false);
  assert.equal(left.includes(alice), true);
});
