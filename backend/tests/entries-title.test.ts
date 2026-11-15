/**
 * J.titles (change 8, F122) on the backend: a new entry is named after the
 * send has answered, the title is stored on the entry (migration 042, in the
 * row's metadata) and comes back on the list, today and the entry. Entries on
 * a real Postgres (PGlite) with every migration; the brain is a fake that
 * answers { title }. Nothing here can fail a send or change an entry's words.
 */
import assert from 'node:assert/strict';
import test, { after, before } from 'node:test';
import { applyMigration, asServiceRole, freshDatabase, insertUser, type PGlite } from './support/database.js';
import { pgliteRpc } from './support/pglite-rpc.js';
import { startHarness, type Harness } from './support/harness.js';
import { supabaseEntryStore, type EntryStore } from '../src/entries/store.js';
import { Entry as EntrySchema, ListResponse, SENT_TYPES } from '../src/entries/doors.js';
import { makeStartTitle, writeEntryTitle, TITLE_TIMEOUT_MS } from '../src/entries/title.js';
import { AgentCallError } from '../src/doors/errors.js';

const T0 = Date.parse('2026-10-21T23:00:00.000Z');
const data = <T>(body: unknown) => (body as { data: T }).data;
type Entry = { id: string; text: string; title?: string; clientEntryId?: string; createdAt: string; reading: string };

let db: PGlite;
let entries: EntryStore;
function asService<T extends object>(database: PGlite, store: T): T {
  return Object.fromEntries(Object.entries(store).map(([k, fn]) => [k, (...a: unknown[]) => asServiceRole(database, () => (fn as (...x: unknown[]) => Promise<unknown>)(...a))])) as T;
}
before(async () => {
  db = await freshDatabase();
  entries = asService(db, supabaseEntryStore(pgliteRpc(db)));
});
after(async () => { await db.close(); });

let seq = 0;
const uuid = () => `00000000-0000-4000-8000-${String(++seq).padStart(12, '0')}`;
async function person(h: Harness, database = db): Promise<string> {
  const id = await insertUser(database);
  await database.query(`UPDATE users SET access = 'member' WHERE id = $1`, [id]);
  h.users.set(id, { id, appleUserId: `apple-${id}`, access: 'member' });
  return id;
}
const as = (h: Harness, id: string) => ({ Authorization: `Bearer ${h.asUser(id)}`, 'X-App-Version': '1.0 (42)', 'X-Time-Zone': 'UTC' });
const draft = (text: string) => ({ text, kind: 'typed', clientEntryId: uuid(), createdAt: '2026-10-21T13:02:11.410Z' });
const send = (h: Harness, id: string, body: { clientEntryId: string }) => h.request('POST', '/v2/entries', body, { ...as(h, id), 'Idempotency-Key': body.clientEntryId });
const list = async (h: Harness, id: string) => data<{ entries: Entry[] }>((await h.request('GET', '/v2/entries', undefined, as(h, id))).body).entries;

/** A brain that answers each /titles call from `answer`, and records what it was sent. */
function brain(answer: (messages: string[]) => unknown) {
  const calls: Array<{ path: string; body: { userId: string; messages: string[] }; opts: { timeoutMs: number; retry: string } }> = [];
  return {
    calls,
    post: async <T>(path: string, body: unknown, opts: { timeoutMs: number; retry: string }): Promise<T> => {
      calls.push({ path, body: body as { userId: string; messages: string[] }, opts });
      const out = answer((body as { messages: string[] }).messages);
      if (out instanceof Error) throw out;
      return out as T;
    },
  };
}

test('a new entry is named once, after the send: the title is stored and comes back on the list, today and the entry', async () => {
  const named: Promise<unknown>[] = [];
  const agent = brain(() => ({ title: 'Investor call nerves', basis: 1 }));
  const startTitle = makeStartTitle({ agent, entries, defer: (work) => { named.push(Promise.resolve().then(work)); } });
  const started: Array<{ userId: string; entryId: string; text: string }> = [];
  const h = await startHarness({ entries, now: T0, startIngest: () => undefined, startTitle: (userId, entryId, text) => { started.push({ userId, entryId, text }); startTitle(userId, entryId, text); } });
  try {
    const sam = await person(h);
    const body = draft('  um so I have the investor call tomorrow at ten and I am pretty nervous about it  ');
    const created = await send(h, sam, body);
    assert.equal(created.status, 201);
    const entry = data<{ entry: Entry }>(created.body).entry;
    assert.equal(entry.title, undefined, 'the send answers before any title exists');
    assert.deepEqual(started, [{ userId: sam, entryId: entry.id, text: 'um so I have the investor call tomorrow at ten and I am pretty nervous about it' }]);

    await Promise.all(named);
    await new Promise((r) => setTimeout(r, 20));
    assert.deepEqual(agent.calls.map((c) => [c.path, c.body.userId, c.body.messages.length, c.opts.timeoutMs, c.opts.retry]), [['/titles', sam, 1, TITLE_TIMEOUT_MS, 'none']]);

    const listed = await list(h, sam);
    assert.deepEqual(listed.map((e) => e.title), ['Investor call nerves']);
    assert.doesNotThrow(() => ListResponse.parse({ entries: listed, nextCursor: null }));
    const today = data<{ entries: Entry[] }>((await h.request('GET', '/v2/entries/today', undefined, as(h, sam))).body).entries;
    assert.equal(today[0]!.title, 'Investor call nerves');
    const one = data<{ entry: Entry }>((await h.request('GET', `/v2/entries/${entry.id}`, undefined, as(h, sam))).body).entry;
    assert.equal(one.title, 'Investor call nerves');
    assert.deepEqual({ ...one, title: undefined }, { ...entry, title: undefined }, 'nothing else about the entry changed');

    // A replay is the stored entry (now with its title), and is not named again.
    const replay = await send(h, sam, body);
    assert.equal(replay.status, 200);
    assert.equal(data<{ entry: Entry }>(replay.body).entry.title, 'Investor call nerves');
    assert.equal(started.length, 1, 'a replay never pays for a second title');
    // The same key with other words is still a mismatch: the title did not disturb the send's fingerprint.
    assert.equal((await send(h, sam, { ...body, text: 'other words' } as never)).status, 409);
    assert.equal(started.length, 1);
    assert.equal(h.logLines.join('').includes('Investor'), false, 'no title in the log');
  } finally { await h.close(); }
});

test('with no title writer wired (the default until the founder turns it on), a send asks the brain for nothing but the read', async () => {
  const h = await startHarness({ entries, now: T0 });
  try {
    const sam = await person(h);
    assert.equal((await send(h, sam, draft('walked the long way home by the canal'))).status, 201);
    await new Promise((r) => setTimeout(r, 30));
    assert.deepEqual(h.agentCalls.map((c) => c.path).filter((p) => p === '/titles'), []);
    assert.deepEqual((await list(h, sam)).map((e) => 'title' in e), [false], 'no title key at all, so the app shows the first words');
  } finally { await h.close(); }
});

test('the title writer never replaces the person\'s own title; another person\'s entry and a record are not_found; bad titles are invalid', async () => {
  const h = await startHarness({ entries, now: T0, startIngest: () => undefined });
  try {
    const [sam, ana] = [await person(h), await person(h)];
    const id = data<{ entry: Entry }>((await send(h, sam, draft('got my blood test results back today'))).body).entry.id;
    const set = (userId: string, entryId: string, title: string, source: 'auto' | 'person') => entries.setTitle!({ userId, id: entryId, types: SENT_TYPES, title, source });

    assert.equal(await set(sam, id, 'Blood test results', 'auto'), 'set');
    assert.equal(await set(sam, id, '  Test   results  ', 'auto'), 'set', 'a later auto title (the thread grew) replaces an auto one');
    assert.deepEqual((await list(h, sam)).map((e) => e.title), ['Test results'], 'stored trimmed, one space between words');
    assert.equal(await set(sam, id, 'My own name for it', 'person'), 'set');
    assert.equal(await set(sam, id, 'Blood test results', 'auto'), 'kept');
    assert.deepEqual((await list(h, sam)).map((e) => e.title), ['My own name for it']);

    assert.equal(await set(ana, id, 'Not mine', 'auto'), 'not_found', "another person's entry");
    assert.equal(await set(sam, uuid(), 'No such entry', 'auto'), 'not_found');
    const record = (await db.query<{ id: string }>(`INSERT INTO raw_content (user_id, content_type, content, processing_status) VALUES ($1, 'email', 'a record, not their words', 'pending') RETURNING id`, [sam])).rows[0]!.id;
    assert.equal(await set(sam, record, 'A record', 'auto'), 'not_found', 'only what the person sent is named');
    for (const bad of ['', '   ', 'x'.repeat(81)]) assert.equal(await set(sam, id, bad, 'auto'), 'invalid');
    assert.equal(await entries.setTitle!({ userId: sam, id, types: SENT_TYPES, title: 'Fine', source: 'robot' as never }), 'invalid');

    const row = (await db.query<{ content: string; processing_status: string; metadata: Record<string, string> }>(`SELECT content, processing_status, metadata FROM raw_content WHERE id = $1`, [id])).rows[0]!;
    assert.equal(row.content, 'got my blood test results back today');
    assert.equal(row.processing_status, 'pending', 'the reading state is the brain\'s, untouched');
    assert.deepEqual(Object.keys(row.metadata).sort(), ['app_version', 'client_entry_id', 'journal_title', 'journal_title_source', 'request_hash']);
    assert.equal(row.metadata.journal_title_source, 'person');
  } finally { await h.close(); }
});

test('an old row whose metadata is not an object (JSON null, a string, an array, or no value) is named as an object, never turned into an array (review M1)', async () => {
  const h = await startHarness({ entries, now: T0, startIngest: () => undefined });
  try {
    const sam = await person(h);
    for (const metadata of ['null', '"legacy"', '[1, {"a": 2}]', null]) {
      const id = (await db.query<{ id: string }>(`INSERT INTO raw_content (user_id, content_type, content, processing_status, metadata) VALUES ($1, $2, 'an old journal', 'pending', $3::jsonb) RETURNING id`, [sam, SENT_TYPES[0], metadata])).rows[0]!.id;
      assert.equal(await entries.setTitle!({ userId: sam, id, types: SENT_TYPES, title: 'An old journal', source: 'auto' }), 'set');
      const row = (await db.query<{ kind: string; metadata: Record<string, string> }>(`SELECT jsonb_typeof(metadata) AS kind, metadata FROM raw_content WHERE id = $1`, [id])).rows[0]!;
      assert.equal(row.kind, 'object', `metadata ${metadata} stays an object`);
      assert.deepEqual(row.metadata, { journal_title: 'An old journal', journal_title_source: 'auto' });
      assert.equal(await entries.setTitle!({ userId: sam, id, types: SENT_TYPES, title: 'Mine', source: 'person' }), 'set');
      assert.equal(await entries.setTitle!({ userId: sam, id, types: SENT_TYPES, title: 'An old journal', source: 'auto' }), 'kept');
    }
  } finally { await h.close(); }
});

test('a brain that fails, says nothing, or answers nonsense leaves the entry untitled and never throws; the log carries no words', async () => {
  const lines: string[] = [];
  const stored: string[] = [];
  const store = { setTitle: async (i: { title: string }) => { stored.push(i.title); return 'set' as const; } };
  const run = (answer: unknown, s: { setTitle?: typeof store.setTitle } = store) => writeEntryTitle({ agent: brain(() => answer), entries: s as never, log: (l) => lines.push(l) }, 'user-1', 'entry-1', 'dentist at 3 today, dreading it');

  assert.equal(await run({ title: null }), 'none', 'too little to name, or nothing passed the brain\'s check');
  assert.equal(await run({}), 'none');
  assert.equal(await run({ title: 42 }), 'none');
  assert.equal(await run({ title: '   ' }), 'invalid');
  assert.equal(await run({ title: 'x'.repeat(81) }), 'invalid');
  assert.equal(await run(new AgentCallError({ kind: 'http', status: 404 })), 'brain_failed', 'a brain deployed without /titles');
  assert.equal(await run(new AgentCallError({ kind: 'http', status: 429, spentUsd: 15 } as never)), 'brain_failed', 'over the spend cap');
  assert.equal(await run(new AgentCallError({ kind: 'timeout' })), 'brain_failed');
  assert.equal(await run(new Error('socket hang up')), 'brain_failed');
  assert.deepEqual(stored, [], 'nothing was stored on any of these');
  assert.equal(await run({ title: 'Dreading the dentist' }, {}), 'no_store', 'a store without titles is asked nothing');
  assert.equal(await run({ title: 'Dreading the dentist' }, { setTitle: async () => { throw new Error('entry_set_title failed (42883)'); } }), 'store_failed', 'a database without migration 042');
  assert.equal(await run({ title: ' Dreading  the dentist ' }), 'set');
  assert.deepEqual(stored, ['Dreading the dentist']);
  assert.ok(lines.length >= 5);
  for (const l of lines) assert.match(l, /^\[entry-title\] (brain_failed \((http_\d+|timeout|network|unknown)\)|store_failed)$/);
});

test('migration 042 is additive: entries sent before it list as before, with no title, and can be named after', async () => {
  const old = await freshDatabase({ before: '042' });
  const store = asService(old, supabaseEntryStore(pgliteRpc(old)));
  const h = await startHarness({ entries: store, now: T0, startIngest: () => undefined });
  try {
    const sam = await person(h, old);
    const body = draft('we got the apartment, move in is the first of the month');
    const before042 = data<{ entry: Entry }>((await send(h, sam, body)).body).entry;
    const listedBefore = await list(h, sam);
    assert.deepEqual(listedBefore.map((e) => 'title' in e), [false]);
    await assert.rejects(store.setTitle!({ userId: sam, id: before042.id, types: SENT_TYPES, title: 'We got the apartment', source: 'auto' }), /entry_set_title failed/);

    await applyMigration(old, '042_entry_titles.sql');
    assert.deepEqual(await list(h, sam), listedBefore, 'the same list, byte for byte');
    assert.equal(await store.setTitle!({ userId: sam, id: before042.id, types: SENT_TYPES, title: 'We got the apartment', source: 'auto' }), 'set');
    const after042 = await list(h, sam);
    assert.deepEqual(after042, [{ ...listedBefore[0]!, title: 'We got the apartment' }]);
    assert.doesNotThrow(() => EntrySchema.parse(after042[0]));
    assert.equal((await send(h, sam, body)).status, 200, 'the send still replays');
    // Closed to everyone but the service role, like every entry function.
    for (const role of ['anon', 'authenticated']) {
      await assert.rejects(old.transaction(async (tx) => { await tx.query(`SET LOCAL ROLE ${role}`); await tx.query(`SELECT entry_set_title($1, $2, $3, 'x y', 'auto')`, [sam, before042.id, [...SENT_TYPES]]); }), /permission denied/);
    }
  } finally { await h.close(); await old.close(); }
});
