import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { randomUUID } from 'node:crypto';
import test, { before, after } from 'node:test';
import { freshDatabase, asServiceRole, type PGlite } from './support/database.js';
import { pgliteRpc } from './support/pglite-rpc.js';
import { startHarness, type Harness } from './support/harness.js';
import { doorSuite } from './support/door-suite.js';
import { supabaseShareStore, type ShareStore, type ShareDbClient } from '../src/shares/store.js';
import { supabaseEntryStore, type EntryStore } from '../src/entries/store.js';
import { requestHash } from '../src/services/content-insert.js';

const fixture = (name: string) => JSON.parse(readFileSync(join(__dirname, '../../docs/team/contracts/fixtures/07', name), 'utf8'));
const link = fixture('share.create.request.json');
const text = fixture('share.create.request.text.json');
const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const OTHER_GOAL = 'a1b2c3d4-0000-4000-8000-00000000a002';
const NOW = Date.parse('2026-10-21T23:00:00.000Z');
let db: PGlite;
let shares: ShareStore;
let entries: EntryStore;
const ingested: string[] = [];
function service<T extends object>(store: T): T {
  return Object.fromEntries(Object.entries(store).map(([k, fn]) => [k, (...args: unknown[]) => asServiceRole(db, () => fn(...args))])) as T;
}
before(async () => {
  db = await freshDatabase();
  for (const id of [USER, OTHER]) await db.query(`INSERT INTO users (id, apple_user_id, access) VALUES ($1, $2, 'member')`, [id, `apple-${id}`]);
  for (const [id, owner] of [[link.goalId, USER], [OTHER_GOAL, OTHER]]) {
    await db.query(`INSERT INTO goals (id, user_id, title, is_active) VALUES ($1, $2, 'test goal', false)`, [id, owner]);
  }
  const client: ShareDbClient = {
    rpc: pgliteRpc(db).rpc,
    from: () => ({ select: () => ({ eq: (_column, id) => ({ eq: (_ownerColumn, owner) => ({
      maybeSingle: async () => {
        const { rows } = await db.query<{ id: string }>('SELECT id FROM goals WHERE id = $1 AND user_id = $2', [id, owner]);
        return { data: rows[0] ?? null, error: null };
      },
    }) }) }) }),
  };
  shares = service(supabaseShareStore(client));
  entries = service(supabaseEntryStore(pgliteRpc(db)));
});
after(async () => { await db?.close(); });
const stores = () => ({ shares, entries, startIngest: (_u: string, id: string) => { ingested.push(id); } });
const count = async () => (await db.query<{ n: number }>('SELECT count(*)::int AS n FROM raw_content')).rows[0]!.n;
const code = (r: { body: unknown }) => (r.body as { error: { code: string } }).error.code;
async function using(fn: (h: Harness, send: (body: typeof link, key?: string) => ReturnType<Harness['request']>) => Promise<void>, override?: ShareStore) {
  const h = await startHarness({ ...stores(), ...(override ? { shares: override } : {}), now: NOW });
  const auth = { Authorization: `Bearer ${h.asUser(USER)}` };
  try { await fn(h, (body, key = body.clientEntryId) => h.request('POST', '/v2/shares', body, { ...auth, 'Idempotency-Key': key })); }
  finally { await h.close(); }
}

test('link fixture: shared row, words first, metadata only, one ingest', async () => using(async (_h, send) => {
  const res = await send(link);
  assert.equal(res.status, 201);
  const data = (res.body as any).data;
  const expected = fixture('share.create.response.json').data.entry;
  assert.deepEqual(data, { entry: { ...expected, id: data.entry.id }, thing: null });
  const { rows } = await db.query<any>('SELECT * FROM raw_content WHERE id = $1', [data.entry.id]);
  assert.equal(rows[0].content_type, 'shared_link');
  assert.equal(rows[0].content, expected.text);
  assert.deepEqual(Object.keys(rows[0].metadata).sort(), ['client_entry_id', 'goal_choice', 'goal_id', 'request_hash', 'url']);
  assert.equal(rows[0].metadata.url, link.url);
  assert.equal(rows[0].metadata.goal_id, link.goalId);
  assert.equal(rows[0].metadata.goal_choice, 'kept');
  assert.equal(ingested.filter((id) => id === data.entry.id).length, 1);
}));

test('text fixture: minimal response and immediate shared journal rows', async () => using(async (h, send) => {
  const res = await send(text);
  assert.equal(res.status, 201);
  const data = (res.body as any).data;
  const expected = fixture('share.create.response.minimal.json').data;
  assert.deepEqual(data, { ...expected, entry: { ...expected.entry, id: data.entry.id } });
  for (const path of ['/v2/entries/today', '/v2/entries']) {
    const listed = await h.request('GET', path, undefined, { Authorization: `Bearer ${h.asUser(USER)}` });
    assert.equal((listed.body as any).data.entries.find((e: any) => e.id === data.entry.id).kind, 'shared');
  }
  await db.query('DELETE FROM raw_content WHERE id = $1', [data.entry.id]);
}));

test('retries: one row and ingest, mismatch and header equality', async () => using(async (_h, send) => {
  const body = { ...text, clientEntryId: randomUUID() };
  const n = await count(); const calls = ingested.length;
  assert.equal((await send(body)).status, 201);
  assert.equal((await send(body)).status, 200);
  assert.equal(code(await send({ ...body, text: 'changed' })), 'idempotency_mismatch');
  assert.equal(code(await send(body, randomUUID())), 'invalid_request');
  assert.equal(await count(), n + 1); assert.equal(ingested.length, calls + 1);
}));

test('ownership, goal choice, URLs, age reject before writing; skew clamps', async () => using(async (_h, send) => {
  const n = await count();
  for (const [patch, expected] of [
    [{ goalId: OTHER_GOAL }, 'not_found'], [{ goalId: randomUUID() }, 'not_found'],
    [{ goalChoice: 'none' }, 'invalid_request'], [{ goalId: undefined }, 'invalid_request'],
    [{ url: 'ftp://example.com' }, 'invalid_request'], [{ url: 'https://user:pw@example.com' }, 'invalid_request'],
    [{ url: 'https://h:8443/' }, 'invalid_request'], [{ url: 'https://h/' + 'x'.repeat(2039) }, 'invalid_request'],
    [{ url: 'javascript:alert(1)' }, 'invalid_request'], [{ url: 'https://h/\u0000' }, 'invalid_request'],
    [{ sharedAt: new Date(NOW - 31 * 86400000).toISOString() }, 'invalid_request'],
    [{ url: ' ', text: ' ', note: 'only a note' }, 'invalid_request'],
  ] as const) assert.equal(code(await send({ ...link, ...patch, clientEntryId: randomUUID() })), expected);
  assert.equal(await count(), n);
  const r = await send({ ...text, clientEntryId: randomUUID(), url: 'https://example.com/a?b=1#c', sharedAt: new Date(NOW + 6 * 60000).toISOString() });
  assert.equal(r.status, 201);
  assert.equal((r.body as any).data.entry.createdAt, new Date(NOW).toISOString());
  const { rows } = await db.query<any>('SELECT metadata FROM raw_content WHERE id = $1', [(r.body as any).data.entry.id]);
  assert.equal(rows[0].metadata.url, 'https://example.com/a?b=1#c');
}));

test('no content leaks in logs or errors; saving never checks spend', async () => using(async (h, send) => {
  const body = { ...text, clientEntryId: randomUUID(), note: 'SENTINEL-NOTE' };
  h.limiter.recordSpend(USER, 1e6, NOW);
  assert.equal((await send(body)).status, 201);
  for (const patch of [{ text: 'different' }, { goalChoice: 'kept', goalId: OTHER_GOAL }, { url: 'ftp://h' }]) {
    const res = await send({ ...body, ...patch });
    assert.ok([400, 404, 409].includes(res.status));
    assert.ok(!JSON.stringify(res.body).includes(body.note));
    assert.notEqual(code(res), 'spend_limited');
  }
  assert.ok(!h.logLines.join('').includes(body.note));
}));
test('store failure is an internal envelope without content', async () => using(async (h, send) => {
  const res = await send({ ...text, note: 'SENTINEL-NOTE' });
  assert.equal(res.status, 500); assert.equal(code(res), 'internal');
  assert.ok(!JSON.stringify(res.body).includes('SENTINEL-NOTE'));
  assert.ok(!h.logLines.join('').includes('SENTINEL-NOTE'));
}, { ownsGoal: async () => true, create: async () => { throw new Error('SENTINEL-NOTE'); } }));

doorSuite({
  method: 'POST', path: '/v2/shares', bucket: 'write', validBody: text,
  invalid: { body: { ...text, goalChoice: 'kept' } }, headers: { 'Idempotency-Key': text.clientEntryId },
  otherUsersThing: () => ({ path: '/v2/shares', body: { ...text, goalChoice: 'changed', goalId: OTHER_GOAL } }),
  setup: async () => {
    const e = fixture('share.create.response.minimal.json').data.entry;
    // The suite replays a deterministic fixture row, as entries-doors does.
    await db.query(`INSERT INTO raw_content (id, user_id, content_type, content, content_date, metadata, processing_status) VALUES ($1, $2, 'shared_link', $3, $4, $5, 'pending') ON CONFLICT DO NOTHING`,
      [e.id, USER, e.text, e.createdAt, JSON.stringify({ client_entry_id: text.clientEntryId, request_hash: requestHash('shared_link', JSON.stringify(text)), goal_choice: 'none' })]);
  },
  expect: () => fixture('share.create.response.minimal.json').data, stores, now: NOW,
});
