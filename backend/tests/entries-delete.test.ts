/**
 * BE1.5b (delete): DELETE /v2/entries/:id over the brain's forget route, against a
 * real Postgres (PGlite, every migration through 034, run as service_role). The
 * door never deletes a row itself: it checks ownership, writes a tombstone, and
 * the brain's forget deletes the row. The fake brain here therefore leaves the
 * row in place, which is also how the tests prove "nothing half-deleted".
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test, { after, before } from 'node:test';
import { asServiceRole, freshDatabase, type PGlite } from './support/database.js';
import { pgliteRpc } from './support/pglite-rpc.js';
import { doorSuite } from './support/door-suite.js';
import { startHarness, type AgentRoutes, type Harness } from './support/harness.js';
import { supabaseEntryStore, type EntryStore } from '../src/entries/store.js';
import { requestHash } from '../src/services/content-insert.js';
import { portraitCache } from '../src/you/portrait-cache.js';
import type { Portrait } from '../src/you/portrait-map.js';

const FIXTURES = join(__dirname, '..', '..', 'docs', 'team', 'contracts', 'fixtures', '02');
const fixture = (name: string) => (JSON.parse(readFileSync(join(FIXTURES, name), 'utf8')) as { data: unknown }).data;
const code = (body: unknown) => (body as { error?: { code?: string } }).error?.code;

const T0 = Date.parse('2026-10-21T23:00:00.000Z');
const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const ENTRY = '00000000-0000-4000-8000-000000000101';
const CLIENT = '00000000-0000-4000-8000-000000000901';
const OTHERS_ENTRY = '00000000-0000-4000-8000-000000000102';
const ENTRY2 = '00000000-0000-4000-8000-000000000104';
const CLIENT2 = '00000000-0000-4000-8000-000000000904';
const RECORD = '00000000-0000-4000-8000-000000000103';
const WORDS = 'dentist at 3 today, dreading it';

let db: PGlite;
let entries: EntryStore;
function asService<T extends object>(store: T): T {
  return Object.fromEntries(Object.entries(store).map(([k, fn]) => [k, (...a: unknown[]) => asServiceRole(db, () => (fn as (...x: unknown[]) => Promise<unknown>)(...a))])) as T;
}

before(async () => {
  db = await freshDatabase();
  entries = asService(supabaseEntryStore(pgliteRpc(db)));
  for (const id of [USER, OTHER]) await db.query(`INSERT INTO users (id, apple_user_id, access) VALUES ($1, $2, 'member')`, [id, `apple-${id}`]);
});
after(async () => { await db.close(); });

async function put(id: string, user: string, type: string, text: string, clientEntryId: string | null): Promise<void> {
  const meta = clientEntryId ? { client_entry_id: clientEntryId, request_hash: requestHash(type, text) } : {};
  await db.query(
    `INSERT INTO raw_content (id, user_id, content_type, content, content_date, metadata, processing_status, created_at) VALUES ($1, $2, $3, $4, $5, $6, 'pending', $5) ON CONFLICT (id) DO NOTHING`,
    [id, user, type, text, '2026-10-21T13:02:11.410Z', JSON.stringify(meta)],
  );
}
const rowCount = async (id: string) => (await db.query<{ n: number }>(`SELECT count(*)::int AS n FROM raw_content WHERE id = $1`, [id])).rows[0]!.n;
const tombstones = async (user: string) => (await db.query<{ n: number }>(`SELECT count(*)::int AS n FROM entry_tombstones WHERE user_id = $1`, [user])).rows[0]!.n;

const FORGET = `POST /users/${USER}/entries/${ENTRY}/forget`;
const GONE = { forgotten: true, alreadyGone: false, deleted: { facts: 2, answers: 0, patterns: 1, whys: 0, turns: 1, inferences: 0, goals: 0, files: 0 }, weakened: { facts: 0, answers: 0, patterns: 0, whys: 0 } };
const brainOk = (): { status: number; body: unknown } => ({ status: 200, body: GONE });

async function withHarness(routes: AgentRoutes, fn: (h: Harness, auth: Record<string, string>) => Promise<void>) {
  const h = await startHarness({ entries, startIngest: () => undefined, agentRoutes: routes, now: T0 });
  try {
    await fn(h, { Authorization: `Bearer ${h.asUser(USER)}` });
  } finally {
    await h.close();
  }
}
const del = (h: Harness, auth: Record<string, string>, id = ENTRY, body?: unknown) => h.request('DELETE', `/v2/entries/${id}`, body, auth);
const forgetCalls = (h: Harness) => h.agentCalls.filter((c) => c.path.endsWith('/forget'));

test('setup: the rows the tests use', async () => {
  await put(ENTRY, USER, 'journal_entry', WORDS, CLIENT);
  await put(OTHERS_ENTRY, OTHER, 'journal_entry', 'someone else\'s words', '00000000-0000-4000-8000-000000000902');
  await put(RECORD, USER, 'calendar', 'a calendar record', null);
});

test('a) happy path: 200 { deleted: true }, the brain called once with the token\'s user, the id and confirm', () => withHarness({ [FORGET]: brainOk }, async (h, auth) => {
  const res = await del(h, auth);
  assert.equal(res.status, 200);
  assert.deepEqual((res.body as { data: unknown }).data, fixture('entry.delete.json'));
  const calls = forgetCalls(h);
  assert.equal(calls.length, 1);
  assert.equal(calls[0]!.path, `/users/${USER}/entries/${ENTRY}/forget`);
  assert.deepEqual(calls[0]!.body, { confirm: 'forget' });
}));

test('b) cross-person: not_found, zero brain calls, the row untouched; a body userId is invalid_request', () => withHarness({ [`POST /users/${USER}/entries/${OTHERS_ENTRY}/forget`]: brainOk }, async (h, auth) => {
  const res = await del(h, auth, OTHERS_ENTRY);
  assert.equal(res.status, 404);
  assert.equal(code(res.body), 'not_found');
  assert.equal(h.agentCalls.length, 0);
  assert.equal(await rowCount(OTHERS_ENTRY), 1);
  assert.equal(await tombstones(OTHER), 0);
  const bad = await del(h, auth, ENTRY, { userId: OTHER });
  assert.equal(bad.status, 400);
  assert.equal(code(bad.body), 'invalid_request');
  assert.equal(h.agentCalls.length, 0);
}));

test('c) a record is not an entry: a calendar row of the caller\'s is not_found, zero brain calls', () => withHarness({ [`POST /users/${USER}/entries/${RECORD}/forget`]: brainOk }, async (h, auth) => {
  const res = await del(h, auth, RECORD);
  assert.equal(res.status, 404);
  assert.equal(code(res.body), 'not_found');
  assert.equal(h.agentCalls.length, 0);
  assert.equal(await rowCount(RECORD), 1);
}));

test('d) a deleted entry stays deleted: a late replay of the send is not_found and creates no row; the tombstone is per person', async () => {
  // The brain deletes the row, as the real one does; the fake does it here.
  const routes: AgentRoutes = { [FORGET]: async () => { await db.query(`DELETE FROM raw_content WHERE id = $1`, [ENTRY]); return brainOk(); } };
  await withHarness(routes, async (h, auth) => {
    assert.equal((await del(h, auth)).status, 200);
    assert.equal(await rowCount(ENTRY), 0);
    const send = { text: WORDS, kind: 'typed', clientEntryId: CLIENT, createdAt: '2026-10-21T13:02:11.410Z' };
    const replay = await h.request('POST', '/v2/entries', send, { ...auth, 'Idempotency-Key': CLIENT });
    assert.equal(replay.status, 404);
    assert.equal(code(replay.body), 'not_found');
    assert.equal((await db.query(`SELECT 1 FROM raw_content WHERE user_id = $1 AND metadata->>'client_entry_id' = $2`, [USER, CLIENT])).rows.length, 0);
    const theirs = await h.request('POST', '/v2/entries', send, { Authorization: `Bearer ${h.asUser(OTHER)}`, 'Idempotency-Key': CLIENT });
    assert.equal(theirs.status, 201, 'the same key from another person is that person\'s own entry');
  });
  await put(ENTRY, USER, 'journal_entry', WORDS, null); // restore a row for the tests below (no key: the tombstone stays)
});

const FORGET2 = `POST /users/${USER}/entries/${ENTRY2}/forget`;
const seedPortrait = () => portraitCache.set(USER, {} as Portrait, T0);
const portraitCached = () => portraitCache.get(USER, T0) !== undefined;

test('e) nothing half-deleted: brain 500 failedSteps, a hang and alreadyGone (a fresh entry and key)', async () => {
  await put(ENTRY2, USER, 'journal_entry', WORDS, CLIENT2);
  assert.equal(await tombstones(USER), 1, 'only the first test\'s tombstone before this one');
  await withHarness({ [FORGET2]: () => ({ status: 500, body: { ...GONE, forgotten: false, failedSteps: ['files'] } }) }, async (h, auth) => {
    const res = await del(h, auth, ENTRY2);
    assert.equal(res.status, 502);
    assert.equal(code(res.body), 'upstream_unavailable');
    assert.equal((await h.request('GET', `/v2/entries/${ENTRY2}`, undefined, auth)).status, 200, 'the entry is still there');
    assert.equal(await tombstones(USER), 2, 'and this entry\'s own tombstone exists');
    h.setAgent({ [FORGET2]: brainOk });
    assert.equal((await del(h, auth, ENTRY2)).status, 200, 'the retry finishes');
    h.setAgent({ [FORGET2]: () => 'hang' });
    const hung = await del(h, auth, ENTRY2);
    assert.equal(hung.status, 504);
    assert.equal(code(hung.body), 'upstream_timeout');
    h.setAgent({ [FORGET2]: () => ({ status: 200, body: { ...GONE, forgotten: false, alreadyGone: true } }) });
    const again = await del(h, auth, ENTRY2);
    assert.equal(again.status, 200);
    assert.deepEqual((again.body as { data: unknown }).data, { deleted: true });
  });
});

test('e2) a brain 404 is the route missing, not "gone": upstream_unavailable, the row stays', async () => {
  await put(ENTRY2, USER, 'journal_entry', WORDS, CLIENT2);
  await withHarness({ [FORGET2]: () => ({ status: 404, body: { error: 'not found' } }) }, async (h, auth) => {
    const res = await del(h, auth, ENTRY2);
    assert.equal(res.status, 502);
    assert.equal(code(res.body), 'upstream_unavailable');
    assert.equal(await rowCount(ENTRY2), 1);
  });
});

test('e3) the portrait cache is dropped on every outcome past the brain call, a timeout and a 500 included', async () => {
  await put(ENTRY2, USER, 'journal_entry', WORDS, CLIENT2);
  for (const reply of [() => 'hang' as const, () => ({ status: 500, body: { ...GONE, forgotten: false, failedSteps: ['files'] } }), brainOk]) {
    seedPortrait();
    assert.equal(portraitCached(), true);
    await withHarness({ [FORGET2]: reply }, async (h, auth) => { await del(h, auth, ENTRY2); });
    assert.equal(portraitCached(), false);
  }
});

test('e4) a repeat delete is the same delete: after the row is gone, DELETE again is 200 with no brain call; an id never deleted is still not_found', async () => {
  const routes: AgentRoutes = { [FORGET2]: async () => { await db.query(`DELETE FROM raw_content WHERE id = $1`, [ENTRY2]); return brainOk(); } };
  await put(ENTRY2, USER, 'journal_entry', WORDS, CLIENT2);
  await withHarness(routes, async (h, auth) => {
    assert.equal((await del(h, auth, ENTRY2)).status, 200);
    assert.equal(await rowCount(ENTRY2), 0);
    const calls = forgetCalls(h).length;
    const repeat = await del(h, auth, ENTRY2);
    assert.equal(repeat.status, 200, 'the phone never heard the first 200');
    assert.deepEqual((repeat.body as { data: unknown }).data, fixture('entry.delete.json'));
    assert.equal(forgetCalls(h).length, calls, 'the row is gone: nothing left for the brain to do');
    const never = await del(h, auth, '00000000-0000-4000-8000-0000000009ff');
    assert.equal(never.status, 404);
    // Another person's deleted id is not theirs to see as deleted.
    const theirs = await h.request('DELETE', `/v2/entries/${ENTRY2}`, undefined, { Authorization: `Bearer ${h.asUser(OTHER)}` });
    assert.equal(theirs.status, 404);
  });
});

test('e5) an entry with no client key is tombstoned by id too (a repeat delete answers 200)', async () => {
  const OLD = '00000000-0000-4000-8000-000000000105';
  await put(OLD, USER, 'journal_entry', 'an old-app entry', null);
  const routes: AgentRoutes = { [`POST /users/${USER}/entries/${OLD}/forget`]: async () => { await db.query(`DELETE FROM raw_content WHERE id = $1`, [OLD]); return brainOk(); } };
  await withHarness(routes, async (h, auth) => {
    assert.equal((await del(h, auth, OLD)).status, 200);
    assert.equal((await del(h, auth, OLD)).status, 200);
  });
});

test('e6) H1: deleting an entry deletes Retro\'s stored reply to it (031 conversation_sends by the entry\'s key), and only that one', async () => {
  const E = '00000000-0000-4000-8000-000000000106';
  const K = '00000000-0000-4000-8000-000000000906';
  await put(E, USER, 'journal_entry', 'a note with a reply', K);
  const reply = JSON.stringify({ text: 'a reply that quotes the note', intent: 'chat', used: [] });
  for (const [user, key] of [[USER, K], [USER, CLIENT2], [OTHER, K]] as const) {
    await db.query(`INSERT INTO conversation_sends (user_id, client_turn_id, text_hash, state, reply, started_at, finished_at) VALUES ($1, $2, 'h', 'done', $3, now(), now()) ON CONFLICT DO NOTHING`, [user, key, reply]);
  }
  const replies = async (user: string, key: string) => (await db.query<{ n: number }>(`SELECT count(*)::int AS n FROM conversation_sends WHERE user_id = $1 AND client_turn_id = $2`, [user, key])).rows[0]!.n;
  await withHarness({ [`POST /users/${USER}/entries/${E}/forget`]: async () => { await db.query(`DELETE FROM raw_content WHERE id = $1`, [E]); return brainOk(); } }, async (h, auth) => {
    assert.equal((await del(h, auth, E)).status, 200);
  });
  assert.equal(await replies(USER, K), 0, 'the reply to the deleted entry is gone');
  assert.equal(await replies(USER, CLIENT2), 1, 'another entry\'s reply stays');
  assert.equal(await replies(OTHER, K), 1, 'another person\'s row with the same key stays');
});

test('f) the log line names no text or id', () => withHarness({ [FORGET]: brainOk }, async (h, auth) => {
  await del(h, auth);
  const line = h.logLines.find((l) => l.includes('entries.delete'));
  assert.ok(line, 'the door logged');
  assert.equal(line.includes(WORDS), false);
  assert.equal(line.includes(ENTRY), false);
  assert.equal(line.includes('forget'), false);
  assert.equal(JSON.parse(line).door, 'entries.delete');
}));

test('h) migration 034: anon and authenticated reach neither the table nor the functions; entry_create keeps its signature', async () => {
  for (const role of ['anon', 'authenticated']) {
    await db.exec(`SET ROLE ${role}`);
    try {
      await assert.rejects(db.query(`SELECT * FROM entry_tombstones`), /permission denied/);
      await assert.rejects(db.query(`SELECT entry_tombstoned($1, $2)`, [USER, ENTRY]), /permission denied/);
      await assert.rejects(db.query(`SELECT entry_tombstone($1, $2, $3, now())`, [USER, ENTRY, ['journal_entry']]), /permission denied/);
    } finally {
      await db.exec('RESET ROLE');
    }
  }
  const sig = await db.query<{ args: string }>(`SELECT pg_get_function_identity_arguments(oid) AS args FROM pg_proc WHERE proname = 'entry_create'`);
  assert.equal(sig.rows.length, 1, 'one entry_create, not an overload');
  assert.equal(sig.rows[0]!.args, 'p_user uuid, p_client_entry_id text, p_content_type text, p_content text, p_content_date timestamp with time zone, p_request_hash text, p_app_version text, p_zone text, p_now timestamp with time zone');
});

test('i) the 90-day prune is real: only this person\'s tombstones older than 90 days go', async () => {
  const days = (n: number) => new Date(T0 - n * 86_400_000).toISOString();
  const ids = { old: '00000000-0000-4000-8000-0000000a0001', recent: '00000000-0000-4000-8000-0000000a0002', theirs: '00000000-0000-4000-8000-0000000a0003' };
  await db.query(`INSERT INTO entry_tombstones (user_id, entry_id, client_entry_id, deleted_at) VALUES ($1,$2,'k-old',$3), ($1,$4,'k-recent',$5), ($6,$7,'k-theirs',$3)`, [USER, ids.old, days(91), ids.recent, days(89), OTHER, ids.theirs]);
  await put(ENTRY, USER, 'journal_entry', WORDS, null);
  await asServiceRole(db, () => db.query(`SELECT entry_tombstone($1, $2, $3, $4)`, [USER, ENTRY, ['journal_entry'], new Date(T0).toISOString()]));
  const left = async (id: string) => (await db.query(`SELECT 1 FROM entry_tombstones WHERE entry_id = $1`, [id])).rows.length;
  assert.equal(await left(ids.old), 0, 'older than 90 days: pruned');
  assert.equal(await left(ids.recent), 1, '89 days: kept');
  assert.equal(await left(ids.theirs), 1, 'another person\'s old row: untouched');
});

doorSuite({
  method: 'DELETE', path: `/v2/entries/${ENTRY}`, bucket: 'write',
  invalid: { body: { userId: OTHER } },
  otherUsersThing: async () => `/v2/entries/${OTHERS_ENTRY}`,
  agent: { route: FORGET, ok: brainOk, missing404: { status: 502, code: 'upstream_unavailable' } },
  expect: () => fixture('entry.delete.json'),
  stores: () => ({ entries, startIngest: () => undefined }),
  now: T0,
});

// The old app's DELETE /content/:id goes through the same forget (followups.md, BR.goal-read: it deleted raw_content directly).
test('legacy DELETE /content/:id hands the id to the brain\'s forget and never deletes a row itself', async () => {
  const { default: express } = await import('express');
  const { deleteContentHandler } = await import('../src/routes/content-delete.js');
  const calls: [string, string][] = [];
  let fail = false;
  const app = express();
  app.use((req, _res, next) => { req.user = { id: USER, appleUserId: 'apple-1' }; next(); });
  const order: string[] = [];
  app.delete('/content/:id', deleteContentHandler({
    tombstone: async (u, id) => { order.push('tombstone'); calls.push([u, id]); },
    forget: async (u, id) => { order.push('forget'); calls.push([u, id]); if (fail) throw new Error(WORDS); },
  }));
  const server = app.listen(0, '127.0.0.1');
  await new Promise<void>((resolve) => server.once('listening', () => resolve()));
  const base = `http://127.0.0.1:${(server.address() as import('node:net').AddressInfo).port}`;
  try {
    const ok = await fetch(`${base}/content/${ENTRY}`, { method: 'DELETE' });
    assert.equal(ok.status, 200);
    assert.deepEqual(order, ['tombstone', 'forget'], 'the tombstone first, as the door does');
    assert.deepEqual(calls, [[USER, ENTRY], [USER, ENTRY]]);
    assert.equal((await fetch(`${base}/content/not-an-id`, { method: 'DELETE' })).status, 400);
    assert.equal(calls.length, 2, 'a bad id never reaches the brain');
    fail = true;
    seedPortrait();
    const bad = await fetch(`${base}/content/${ENTRY}`, { method: 'DELETE' });
    assert.equal(bad.status, 500);
    assert.equal((await bad.text()).includes(WORDS), false, 'the brain\'s words never reach the app');
    assert.equal(portraitCached(), false, 'a failed forget may still have finished: the portrait is dropped');
  } finally {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
});

// 044 / brain165: both sides serialize on the entry even when an older row has no client key.
test('entry tombstones hold the same per-entry transaction lock as brain165, with and without a client key', async () => {
  for (const [entryId, clientKey] of [
    ['00000000-0000-4000-8000-000000000411', null],
    ['00000000-0000-4000-8000-000000000412', '00000000-0000-4000-8000-000000000912'],
  ] as const) {
    await db.exec('BEGIN');
    try {
      await put(entryId, USER, 'journal_entry', WORDS, clientKey);
      const result = await asServiceRole(db, () => db.query<{ held: boolean }>(
        `SELECT entry_tombstone($1, $2, $3, $4) AS held`,
        [USER, entryId, ['journal_entry'], new Date(T0).toISOString()],
      ));
      assert.equal(result.rows[0]!.held, true);
      const locks = await db.query<{ held: boolean }>(`
        SELECT EXISTS (
          SELECT 1 FROM pg_locks
           WHERE locktype = 'advisory' AND pid = pg_backend_pid() AND granted AND objsubid = 1
             AND classid::bigint = ((hashtextextended('entry_link:' || $1::text || ':' || $2::text, 0) >> 32) & 4294967295)
             AND objid::bigint = (hashtextextended('entry_link:' || $1::text || ':' || $2::text, 0) & 4294967295)
        ) AS held`, [USER, entryId]);
      assert.equal(locks.rows[0]!.held, true, `the entry lock is required for ${clientKey ? 'keyed' : 'legacy'} entries`);
    } finally {
      await db.exec('ROLLBACK');
    }
  }
});
