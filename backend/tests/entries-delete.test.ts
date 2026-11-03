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

const FIXTURES = join(__dirname, '..', '..', 'docs', 'team', 'contracts', 'fixtures', '02');
const fixture = (name: string) => (JSON.parse(readFileSync(join(FIXTURES, name), 'utf8')) as { data: unknown }).data;
const code = (body: unknown) => (body as { error?: { code?: string } }).error?.code;

const T0 = Date.parse('2026-10-21T23:00:00.000Z');
const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const ENTRY = '00000000-0000-4000-8000-000000000101';
const CLIENT = '00000000-0000-4000-8000-000000000901';
const OTHERS_ENTRY = '00000000-0000-4000-8000-000000000102';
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

test('e) nothing half-deleted: brain 500 failedSteps, a hang and alreadyGone', async () => {
  await db.query(`UPDATE raw_content SET metadata = $2 WHERE id = $1`, [ENTRY, JSON.stringify({ client_entry_id: CLIENT, request_hash: requestHash('journal_entry', WORDS) })]);
  await withHarness({ [FORGET]: () => ({ status: 500, body: { ...GONE, forgotten: false, failedSteps: ['files'] } }) }, async (h, auth) => {
    const res = await del(h, auth);
    assert.equal(res.status, 502);
    assert.equal(code(res.body), 'upstream_unavailable');
    assert.equal((await h.request('GET', `/v2/entries/${ENTRY}`, undefined, auth)).status, 200, 'the entry is still there');
    assert.equal(await tombstones(USER), 1, 'and the tombstone exists');
    h.setAgent({ [FORGET]: brainOk });
    assert.equal((await del(h, auth)).status, 200, 'the retry finishes');
    h.setAgent({ [FORGET]: () => 'hang' });
    const hung = await del(h, auth);
    assert.equal(hung.status, 504);
    assert.equal(code(hung.body), 'upstream_timeout');
    h.setAgent({ [FORGET]: () => ({ status: 200, body: { ...GONE, forgotten: false, alreadyGone: true } }) });
    const again = await del(h, auth);
    assert.equal(again.status, 200);
    assert.deepEqual((again.body as { data: unknown }).data, { deleted: true });
  });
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
      await assert.rejects(db.query(`SELECT entry_tombstone($1, $2, $3, now())`, [USER, ENTRY, CLIENT]), /permission denied/);
    } finally {
      await db.exec('RESET ROLE');
    }
  }
  const sig = await db.query<{ args: string }>(`SELECT pg_get_function_identity_arguments(oid) AS args FROM pg_proc WHERE proname = 'entry_create'`);
  assert.equal(sig.rows.length, 1, 'one entry_create, not an overload');
  assert.equal(sig.rows[0]!.args, 'p_user uuid, p_client_entry_id text, p_content_type text, p_content text, p_content_date timestamp with time zone, p_request_hash text, p_app_version text, p_zone text, p_now timestamp with time zone');
  const old = await db.query(`SELECT 1 FROM entry_tombstones WHERE deleted_at < now() - interval '90 days'`);
  assert.equal(old.rows.length, 0);
});

doorSuite({
  method: 'DELETE', path: `/v2/entries/${ENTRY}`, bucket: 'write',
  invalid: { body: { userId: OTHER } },
  otherUsersThing: async () => `/v2/entries/${OTHERS_ENTRY}`,
  agent: { route: FORGET, ok: brainOk },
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
  app.delete('/content/:id', deleteContentHandler({ forget: async (u, id) => { calls.push([u, id]); if (fail) throw new Error(WORDS); } }));
  const server = app.listen(0, '127.0.0.1');
  await new Promise<void>((resolve) => server.once('listening', () => resolve()));
  const base = `http://127.0.0.1:${(server.address() as import('node:net').AddressInfo).port}`;
  try {
    const ok = await fetch(`${base}/content/${ENTRY}`, { method: 'DELETE' });
    assert.equal(ok.status, 200);
    assert.deepEqual(calls, [[USER, ENTRY]]);
    assert.equal((await fetch(`${base}/content/not-an-id`, { method: 'DELETE' })).status, 400);
    assert.equal(calls.length, 1, 'a bad id never reaches the brain');
    fail = true;
    const bad = await fetch(`${base}/content/${ENTRY}`, { method: 'DELETE' });
    assert.equal(bad.status, 500);
    assert.equal((await bad.text()).includes(WORDS), false, 'the brain\'s words never reach the app');
  } finally {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
});
