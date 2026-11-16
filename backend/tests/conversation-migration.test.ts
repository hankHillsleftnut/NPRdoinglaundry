/**
 * Migration 031 (conversation_sends), on a database built the way staging is:
 * it applies after 001-029; nothing but service_role's functions reach the
 * table; deleting the person deletes their rows; rows older than 48 hours are
 * pruned by `conversation_send_begin`. Migration 044 re-declares that function
 * with the tombstone check, under the replay-key lock `entry_tombstone` holds.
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
  assert.deepEqual(f.rows.map((r) => r.proname), ['conversation_send_begin', 'conversation_send_finish', 'conversation_send_forget_attempt', 'conversation_send_refused'], '031\'s three, and 044\'s refusal count');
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

// ── 044: a deleted entry's key (PR #408 review) ──────────────────────────────

const ENTRY_KEY = '00000000-0000-4000-8000-000000000a0c';

async function putEntry(user: string, clientEntryId: string | null): Promise<string> {
  const { rows } = await db.query<{ id: string }>(
    `INSERT INTO raw_content (user_id, content_type, content, content_date, metadata, processing_status)
     VALUES ($1, 'entry', 'words', $2, $3::jsonb, 'pending') RETURNING id`,
    [user, NOW, JSON.stringify(clientEntryId === null ? {} : { client_entry_id: clientEntryId })],
  );
  return rows[0]!.id;
}

/** The transaction-level advisory locks this session holds, as (classid, objid) pairs. */
const heldKeyLocks = async () => (await db.query<{ k: string }>(
  `SELECT classid::int4 || ':' || objid::int4 AS k FROM pg_locks WHERE locktype = 'advisory' AND objsubid = 2 AND pid = pg_backend_pid()`,
)).rows.map((r) => r.k);
const keyLock = async (user: string, key: string) => (await db.query<{ k: string }>(
  `SELECT hashtext($1::text) || ':' || hashtext($2::text) AS k`, [user, key],
)).rows[0]!.k;

for (const stored of ['lower', 'upper'] as const) {
  test(`044: begin answers deleted for a tombstoned key stored in ${stored} case, makes no row, and the stored reply is gone`, async () => {
    const key = `00000000-0000-4000-8000-000000000b0${stored === 'lower' ? 'a' : 'b'}`;
    assert.deepEqual(await begin(alice, key, 'h'), { outcome: 'new' });
    const entry = await putEntry(alice, stored === 'upper' ? key.toUpperCase() : key);
    await asServiceRole(db, () => db.query(`SELECT entry_tombstone($1, $2, ARRAY['entry'], $3)`, [alice, entry, NOW]));
    assert.equal((await db.query('SELECT 1 FROM conversation_sends WHERE client_turn_id = $1', [key])).rows.length, 0);
    assert.deepEqual(await begin(alice, key, 'h'), { outcome: 'deleted' });
    assert.deepEqual(await begin(alice, key, 'other-words'), { outcome: 'deleted' }, 'before the mismatch check');
    assert.equal((await db.query('SELECT 1 FROM conversation_sends WHERE client_turn_id = $1', [key])).rows.length, 0, 'no fresh row for the brain call');
  });
}

test('044: another person\'s tombstone, and a tombstone with no key, block nobody', async () => {
  const carol = await insertUser(db);
  const keyed = await putEntry(carol, ENTRY_KEY);
  const unkeyed = await putEntry(alice, null);
  await asServiceRole(db, async () => {
    await db.query(`SELECT entry_tombstone($1, $2, ARRAY['entry'], $3)`, [carol, keyed, NOW]);
    await db.query(`SELECT entry_tombstone($1, $2, ARRAY['entry'], $3)`, [alice, unkeyed, NOW]);
  });
  assert.deepEqual(await begin(alice, ENTRY_KEY, 'h'), { outcome: 'new' });
});

test('044: begin and entry_tombstone take the same replay-key lock, whatever case the key was stored in', async () => {
  const key = '00000000-0000-4000-8000-000000000b0c';
  const lower = await keyLock(alice, key);
  await db.exec('BEGIN');
  try {
    await db.query(`SELECT conversation_send_begin($1, $2, 'h', $3)`, [alice, key, NOW]);
    assert.deepEqual(await heldKeyLocks(), [lower]);
  } finally {
    await db.exec('ROLLBACK');
  }
  for (const storedKey of [key, key.toUpperCase()]) {
    const entry = await putEntry(alice, storedKey);
    await db.exec('BEGIN');
    try {
      await db.query(`SELECT entry_tombstone($1, $2, ARRAY['entry'], $3)`, [alice, entry, NOW]);
      const held = await heldKeyLocks();
      assert.equal(held.includes(lower), true, 'the lock begin waits on');
      assert.equal(held.includes(await keyLock(alice, storedKey)), true, 'the lock entry_create waits on (034)');
    } finally {
      await db.exec('ROLLBACK');
    }
  }
});

test('044: the tombstone lookup has its own index on the lower-cased key', async () => {
  const defs = (await db.query<{ indexdef: string }>(`SELECT indexdef FROM pg_indexes WHERE indexname = 'entry_tombstones_client_key_lower'`)).rows;
  assert.equal(defs.length, 1);
  assert.match(defs[0]!.indexdef, /user_id, lower\(client_entry_id\)/);
});

test('044: begin takes the key lock before the 48 hour prune, so the prune cannot hold a row entry_tombstone is waiting to delete', async () => {
  const src = (await db.query<{ prosrc: string }>(`SELECT prosrc FROM pg_proc WHERE proname = 'conversation_send_begin'`)).rows[0]!.prosrc;
  const lock = src.indexOf('PERFORM pg_advisory_xact_lock');
  const prune = src.indexOf('DELETE FROM conversation_sends');
  assert.ok(lock >= 0 && prune >= 0);
  assert.ok(lock < prune, 'lock, then prune');
});

test('044: refusals are counted on the pending row only, answered by begin, and closed to anon and authenticated', async () => {
  const key = '00000000-0000-4000-8000-000000000b0d';
  const refused = (user: string) => asServiceRole(db, async () => (await db.query<{ n: number }>(`SELECT conversation_send_refused($1, $2) AS n`, [user, key])).rows[0]!.n);
  assert.equal(await refused(alice), 0, 'no row: nothing to count');
  assert.deepEqual(await begin(alice, key, 'h'), { outcome: 'new' });
  assert.equal(await refused(alice), 1);
  assert.equal(await refused(alice), 2);
  const pending = await begin(alice, key, 'h', '2026-10-21T15:41:00.000Z');
  assert.equal(pending.outcome, 'pending');
  assert.equal(pending.refusals, 2);
  await asServiceRole(db, () => db.query(`SELECT conversation_send_finish($1, $2, $3::jsonb, $4)`, [alice, key, JSON.stringify({ text: '', intent: 'fyi', used: [] }), NOW]));
  assert.equal(await refused(alice), 0, 'a done row is not counted');
  for (const role of ['anon', 'authenticated']) {
    await assert.rejects(asRole(role, () => db.query(`SELECT conversation_send_refused($1, $2)`, [alice, key])), /permission denied/);
  }
});
