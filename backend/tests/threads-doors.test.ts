/**
 * The thread doors (changes 6 and 36; F120, F137) against a real Postgres
 * (PGlite: migration 041, and the brain's conversation_turns for recovery) and
 * the harness's scripted brain.
 *   - the endless journal: first thread, same thread, a gap break, a topic break
 *     (fake models), short messages never break, links are judged by the clock;
 *   - exactly once: a replay is the same message in the same thread at the same
 *     position, and the detector is not asked twice; other words are 409;
 *   - named threads: the side list's new thread is 'manual'; another person's is 404;
 *   - reading: one thread in position order, the list with how each thread began;
 *   - the reply: stored as a Retro message (never in raw_content), the brain gets the
 *     entry id and the thread (never a body userId), one brain call for N asks,
 *     recovery by entry id, spend 429 resets;
 *   - the door suite on every route.
 */
import assert from 'node:assert/strict';
import test, { before } from 'node:test';
import { doorSuite } from './support/door-suite.js';
import { startHarness, type Harness } from './support/harness.js';
import { asServiceRole, freshDatabase, type PGlite } from './support/database.js';
import { createAgentConversationTables, pgliteConversation } from './support/pglite-conversation.js';
import { pgliteRpc } from './support/pglite-rpc.js';
import { supabaseThreadStore, type ThreadDbClient } from '../src/threads/store.js';
import { GetResponse, ListResponse, ReplyResponse, SendResponse } from '../src/threads/doors.js';
import type { BreakModels, CostLine } from '../src/threads/breaks.js';
import type { SpendGate } from '../src/threads/spend.js';
import { supabaseEntryStore } from '../src/entries/store.js';

const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const T0 = Date.parse('2026-11-14T10:00:00.000Z');
const id = (n: number) => `30000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

let db: PGlite;
before(async () => {
  db = await freshDatabase();
  await createAgentConversationTables(db);
  for (const u of [USER, OTHER]) await db.query(`INSERT INTO users (id, apple_user_id, access) VALUES ($1, $2, 'member')`, [u, `apple-${u}`]);
});

/** rpc with JSON objects as jsonb (arrays stay arrays for text[]), plus the turns select, as service_role. */
function client(): ThreadDbClient {
  const rpc = pgliteRpc(db);
  const turns = pgliteConversation(db, (fn) => asServiceRole(db, fn));
  return {
    rpc: (fn: string, args: Record<string, unknown>) => asServiceRole(db, async () => rpc.rpc(fn, Object.fromEntries(Object.entries(args).map(([k, v]) => [k, v !== null && typeof v === 'object' && !Array.isArray(v) ? JSON.stringify(v) : v])))),
    from: (table) => turns.from(table),
  } as ThreadDbClient;
}
const store = () => supabaseThreadStore(client());
const reset = async () => { await db.exec(`DELETE FROM conversation_turns; DELETE FROM journal_messages; DELETE FROM journal_threads; DELETE FROM entry_tombstones; DELETE FROM raw_content;`); };

/** Fake models: a fixed distance and verdict, and how often each was asked. */
function fakeModels(distance: number, verdict: 'same' | 'new') {
  const calls = { embed: 0, judge: 0 };
  const models: BreakModels = {
    async embed(_t, { onCost }) { calls.embed += 1; onCost?.({ model: 'text-embedding-3-small', usd: 0.000001 }); const cos = 1 - distance; return [[1, 0], [cos, Math.sqrt(Math.max(0, 1 - cos * cos))]]; },
    async judge(_t, _n, { onCost }) { calls.judge += 1; onCost?.({ model: 'claude-haiku-5-5', usd: 0.00002 }); return verdict; },
  };
  return { models, calls };
}
/** A spend gate that allows (or not) and keeps what it was asked to record. */
function fakeSpend(allowed = true) {
  const recorded: CostLine[] = [];
  const gate: SpendGate = { allowed: async () => allowed, record: async (_u, lines) => { recorded.push(...lines); } };
  return { gate, recorded };
}

const quickTimer = (fire: () => void, ms: number) => { const t = setTimeout(fire, Math.min(ms, 1500)); return () => clearTimeout(t); };
const code = (body: unknown) => (body as { error?: { code?: string } }).error?.code;
const data = <T>(res: { body: unknown }) => (res.body as { data: T }).data;
type Sent = { message: { id: string; threadId: string; position: number; kind?: string; url?: string; text: string; replyState?: string }; thread: { id: string; startsThread: boolean; break: { reason: string; at: string | null } } };

async function withDoors(fn: (h: Harness, ingested: string[]) => Promise<void>, opts: { models?: BreakModels; spend?: SpendGate | 'none' } = {}) {
  await reset();
  const ingested: string[] = [];
  const spend = opts.spend === 'none' ? {} : { threadSpend: opts.spend ?? fakeSpend().gate };
  const entries = supabaseEntryStore({ rpc: (fn: string, args: Record<string, unknown>) => asServiceRole(db, async () => pgliteRpc(db).rpc(fn, args)) } as never);
  const h = await startHarness({ now: T0, threads: store(), entries, startIngest: (_u, rid) => { ingested.push(rid); }, ...(opts.models ? { breakModels: opts.models } : {}), ...spend, agentTimer: quickTimer });
  try { await fn(h, ingested); } finally { await h.close(); }
}
const auth = (h: Harness, user = USER) => ({ Authorization: `Bearer ${h.asUser(user)}` });
function journal(h: Harness, n: number, text: string, at: string, extra: Record<string, unknown> = {}, user = USER) {
  const body = { clientMessageId: id(n), kind: 'typed', text, createdAt: at, ...extra };
  return h.request('POST', '/v2/journal/messages', body, { ...auth(h, user), 'Idempotency-Key': id(n) });
}

// ── The endless journal ─────────────────────────────────────────────────────

test('first message starts the first thread; the next joins it; a 6-hour gap by the person\'s clock starts another', () => withDoors(async (h, ingested) => {
  const a = await journal(h, 1, 'Started the redesign today.', '2026-11-14T03:00:00.000Z');
  assert.equal(a.status, 201);
  const sa = data<Sent>(a);
  assert.deepEqual([sa.thread.id, sa.thread.startsThread, sa.thread.break.reason, sa.message.position], [id(1), true, 'first', 1], 'a new thread takes the id of the message that starts it');
  assert.equal(sa.thread.break.at, '2026-11-14T03:00:00.000Z');
  SendResponse.parse(sa);

  const b = data<Sent>(await journal(h, 2, 'The colours are still wrong.', '2026-11-14T03:30:00.000Z'));
  assert.deepEqual([b.thread.id, b.thread.startsThread, b.message.position], [id(1), false, 2]);

  // Written 6 h after the last message (the person's moment decides, not when it arrives).
  const c = data<Sent>(await journal(h, 3, 'Dinner with Sam later.', '2026-11-14T09:30:00.000Z'));
  assert.deepEqual([c.thread.id, c.thread.break.reason, c.message.position], [id(3), 'gap', 1]);
  assert.equal(ingested.length, 3, 'each new entry is read by the brain once');
}));

test('exactly once: a replay is the same message in the same thread; the detector is not asked twice; other words are 409', async () => {
  const fake = fakeModels(0.9, 'new');
  await withDoors(async (h, ingested) => {
    await journal(h, 1, 'Writing my talk for the meetup.', '2026-11-14T09:00:00.000Z');
    const first = await journal(h, 2, 'My sister just told me she is pregnant!', '2026-11-14T09:10:00.000Z');
    assert.equal(first.status, 201);
    const calls = { ...fake.calls };
    const again = await journal(h, 2, 'My sister just told me she is pregnant!', '2026-11-14T09:10:00.000Z');
    assert.equal(again.status, 200);
    assert.deepEqual(data(again), data(first), 'byte-for-byte the same answer');
    assert.deepEqual(fake.calls, calls, 'no second embedding or judge call');
    assert.equal(ingested.length, 2, 'no second read');
    const other = await journal(h, 2, 'Different words under the same id.', '2026-11-14T09:10:00.000Z');
    assert.deepEqual([other.status, code(other.body)], [409, 'idempotency_mismatch']);
    const wrongKey = await h.request('POST', '/v2/journal/messages', { clientMessageId: id(9), kind: 'typed', text: 'x y z w', createdAt: '2026-11-14T09:11:00.000Z' }, { ...auth(h), 'Idempotency-Key': id(8) });
    assert.deepEqual([wrongKey.status, code(wrongKey.body)], [400, 'invalid_request']);
    const rows = await db.query(`SELECT 1 FROM raw_content WHERE user_id = $1`, [USER]);
    assert.equal(rows.rows.length, 2);
  }, { models: fake.models });
});

test('topic break: past the gate the judge decides; the thread records why, with numbers only', async () => {
  const fake = fakeModels(0.62, 'new');
  await withDoors(async (h) => {
    await journal(h, 1, 'Trying to get back into running, legs are dead.', '2026-11-14T09:00:00.000Z');
    const s = data<Sent>(await journal(h, 2, 'Need to remember to renew the car insurance.', '2026-11-14T09:05:00.000Z'));
    assert.deepEqual([s.thread.id, s.thread.break.reason, s.thread.startsThread], [id(2), 'topic', true]);
    assert.deepEqual(fake.calls, { embed: 1, judge: 1 }, 'one embedding and one model call for the send');
    const row = (await db.query<{ break_detail: Record<string, unknown> }>(`SELECT break_detail FROM journal_threads WHERE id = $1`, [id(2)])).rows[0]!;
    assert.deepEqual(row.break_detail, { gapSeconds: 300, distance: 0.62, judge: 'new', rule: 'judge' });
    assert.ok(!JSON.stringify(row.break_detail).includes('insurance'), 'never the words');
    assert.ok(h.logLines.every((l) => !l.includes('insurance')));
    // Short replies never break, and no model is asked.
    const before = { ...fake.calls };
    const ok = data<Sent>(await journal(h, 3, 'haha yes', '2026-11-14T09:06:00.000Z'));
    assert.deepEqual([ok.thread.id, ok.message.position], [id(2), 2]);
    assert.deepEqual(fake.calls, before);
  }, { models: fake.models });
});

test('M2: the topic check spends under the cap and is written to the ledger; over the cap it is skipped; no gate, no calls', async () => {
  const fake = fakeModels(0.62, 'new');
  const spend = fakeSpend(true);
  await withDoors(async (h) => {
    await journal(h, 1, 'Trying to get back into running, legs are dead.', '2026-11-14T09:00:00.000Z');
    await journal(h, 2, 'Need to remember to renew the car insurance.', '2026-11-14T09:05:00.000Z');
    assert.deepEqual(spend.recorded.map((l) => l.model), ['text-embedding-3-small', 'claude-haiku-5-5']);
    assert.ok(h.logLines.some((l) => l.includes('"door":"journal.send"') && l.includes('costUsd')), 'the cost shows in the door log line');
  }, { models: fake.models, spend: spend.gate });

  const capped = fakeModels(0.9, 'new');
  await withDoors(async (h) => {
    await journal(h, 1, 'Trying to get back into running, legs are dead.', '2026-11-14T09:00:00.000Z');
    const s = data<Sent>(await journal(h, 2, 'Need to remember to renew the car insurance.', '2026-11-14T09:05:00.000Z'));
    assert.equal(s.thread.id, id(1), 'stored as usual, in the same thread');
    assert.deepEqual(capped.calls, { embed: 0, judge: 0 }, 'no journal text sent to a provider over the cap');
    const row = (await db.query<{ n: string }>(`SELECT count(*)::text n FROM journal_threads`)).rows[0]!;
    assert.equal(row.n, '1');
  }, { models: capped.models, spend: fakeSpend(false).gate });

  // B10: the spend read starts with the tail read, once per send, and only when the topic check can run at all.
  const asked: string[] = [];
  const counting: SpendGate = { allowed: async (userId) => { asked.push(userId); return true; }, record: async () => undefined };
  await withDoors(async (h) => {
    await journal(h, 1, 'Trying to get back into running, legs are dead.', '2026-11-14T09:00:00.000Z');
    assert.equal(asked.length, 1, 'a first message asks (the tail is not known yet) and breaks on the clock anyway');
    await journal(h, 2, 'ok then', '2026-11-14T09:01:00.000Z');
    assert.equal(asked.length, 1, 'a message too short for the topic check never asks');
    await h.request('POST', '/v2/journal/messages', { clientMessageId: id(3), kind: 'link', url: 'https://example.com/a', createdAt: '2026-11-14T09:02:00.000Z' }, { ...auth(h), 'Idempotency-Key': id(3) });
    assert.equal(asked.length, 1, 'a link never asks');
    const s = data<Sent>(await journal(h, 4, 'Need to remember to renew the car insurance.', '2026-11-14T09:05:00.000Z'));
    assert.deepEqual([asked.length, s.thread.break.reason], [2, 'topic'], 'a topic-checked message asks exactly once');
  }, { models: fakeModels(0.9, 'new').models, spend: counting });

  const ungated = fakeModels(0.9, 'new');
  await withDoors(async (h) => {
    await journal(h, 1, 'Trying to get back into running, legs are dead.', '2026-11-14T09:00:00.000Z');
    await journal(h, 2, 'Need to remember to renew the car insurance.', '2026-11-14T09:05:00.000Z');
    assert.deepEqual(ungated.calls, { embed: 0, judge: 0 }, 'models without a working spend gate are never called');
  }, { models: ungated.models, spend: 'none' });
});

test('the judge says same: the message stays, even far past the gate', async () => {
  const fake = fakeModels(0.7, 'same');
  await withDoors(async (h) => {
    await journal(h, 1, 'Mum called about her 60th in March.', '2026-11-14T09:00:00.000Z');
    const s = data<Sent>(await journal(h, 2, 'Flights from here are already silly expensive though.', '2026-11-14T09:02:00.000Z'));
    assert.deepEqual([s.thread.id, s.message.position], [id(1), 2]);
  }, { models: fake.models });
});

test('topic breaks off (no models): only the clock breaks', () => withDoors(async (h) => {
  await journal(h, 1, 'Trying to get back into running.', '2026-11-14T09:00:00.000Z');
  const s = data<Sent>(await journal(h, 2, 'Totally unrelated: booked a pottery class!', '2026-11-14T09:05:00.000Z'));
  assert.equal(s.thread.id, id(1));
}));

test('kinds: a voice transcript and a link placeholder; a link is judged by the clock only', async () => {
  const fake = fakeModels(0.95, 'new');
  await withDoors(async (h) => {
    const v = data<Sent>(await journal(h, 1, 'transcript of what I said on the walk home', '2026-11-14T09:00:00.000Z', { kind: 'voice' }));
    assert.equal(v.message.kind, 'voice');
    const before = { ...fake.calls };
    const l = await h.request('POST', '/v2/journal/messages', { clientMessageId: id(2), kind: 'link', url: 'https://example.com/a-long-read', text: 'for later', createdAt: '2026-11-14T09:01:00.000Z' }, { ...auth(h), 'Idempotency-Key': id(2) });
    assert.equal(l.status, 201);
    const sl = data<Sent>(l);
    assert.deepEqual([sl.message.kind, sl.message.url, sl.thread.id], ['link', 'https://example.com/a-long-read', id(1)]);
    assert.deepEqual(fake.calls, before, 'a bare address says nothing about the topic');
    const raw = (await db.query<{ content_type: string; metadata: Record<string, unknown> }>(`SELECT content_type, metadata FROM raw_content WHERE metadata->>'client_entry_id' = $1`, [id(2)])).rows[0]!;
    assert.equal(raw.content_type, 'link');
    assert.equal(raw.metadata.link_state, 'unread', 'a placeholder: nothing fetched yet');
    for (const bad of [
      { clientMessageId: id(3), kind: 'link', createdAt: '2026-11-14T09:02:00.000Z' },
      { clientMessageId: id(3), kind: 'link', url: 'javascript:alert(1)', createdAt: '2026-11-14T09:02:00.000Z' },
      { clientMessageId: id(3), kind: 'typed', createdAt: '2026-11-14T09:02:00.000Z' },
      { clientMessageId: id(3), kind: 'typed', text: 'hi', url: 'https://example.com', createdAt: '2026-11-14T09:02:00.000Z' },
      { clientMessageId: id(3), kind: 'typed', text: 'hi', createdAt: '2026-11-14T09:02:00.000Z', userId: OTHER },
    ]) {
      const r = await h.request('POST', '/v2/journal/messages', bad, { ...auth(h), 'Idempotency-Key': id(3) });
      assert.deepEqual([r.status, code(r.body)], [400, 'invalid_request'], JSON.stringify(bad));
    }
  }, { models: fake.models });
});

test('a message of 20,000 characters is stored', () => withDoors(async (h) => {
  const r = await journal(h, 1, 'a'.repeat(20_000), '2026-11-14T09:00:00.000Z');
  assert.equal(r.status, 201);
}));

// ── Named threads and reading ───────────────────────────────────────────────

test('named thread: the side list\'s new thread is manual; another person\'s thread is 404; order is the server\'s', () => withDoors(async (h) => {
  const T = id(500);
  const send = (n: number, text: string, seq: number, user = USER) => h.request('POST', `/v2/threads/${T}/messages`,
    { clientMessageId: id(n), kind: 'typed', text, createdAt: '2026-11-14T09:00:00.000Z', clientSeq: seq }, { ...auth(h, user), 'Idempotency-Key': id(n) });
  const a = await send(1, 'one', 1);
  assert.equal(a.status, 201);
  assert.deepEqual([data<Sent>(a).thread.id, data<Sent>(a).thread.break.reason], [T, 'manual']);
  for (let i = 2; i <= 6; i++) assert.equal((await send(i, `m${i}`, i)).status, 201);
  const theirs = await send(7, 'not yours', 1, OTHER);
  assert.deepEqual([theirs.status, code(theirs.body)], [404, 'not_found']);
  assert.equal((await db.query(`SELECT 1 FROM raw_content WHERE user_id = $1`, [OTHER])).rows.length, 0, 'nothing stored for them');

  const g = await h.request('GET', `/v2/threads/${T}`, undefined, auth(h));
  assert.equal(g.status, 200);
  const got = GetResponse.parse(data(g));
  assert.deepEqual(got.messages.map((m) => [m.position, m.clientSeq]), [[1, 1], [2, 2], [3, 3], [4, 4], [5, 5], [6, 6]]);
  assert.equal(got.thread.break.reason, 'manual');
  const page = GetResponse.parse(data(await h.request('GET', `/v2/threads/${T}?before=4&limit=2`, undefined, auth(h))));
  assert.deepEqual(page.messages.map((m) => m.position), [2, 3], 'the newest two before position 4, oldest first');
  const notMine = await h.request('GET', `/v2/threads/${T}`, undefined, auth(h, OTHER));
  assert.deepEqual([notMine.status, code(notMine.body)], [404, 'not_found']);

  const l = ListResponse.parse(data(await h.request('GET', '/v2/threads', undefined, auth(h))));
  assert.deepEqual(l.threads.map((t) => [t.id, t.messageCount, t.break.reason]), [[T, 6, 'manual']]);
  assert.equal(l.nextCursor, null);
}));

// ── The reply ───────────────────────────────────────────────────────────────

const brainOk = (reply = 'Was it the late coffee again?') => () => ({ status: 200, body: { intent: 'question', reply, used: [{ kind: 'item', id: '00000000-0000-4000-8000-000000000101' }], cut: [{ sentence: 'secret cut', reason: 'x' }] } });
/** The entry brainOk cites, as a live row of the person: a reply citing a gone entry is stored as silent (review H1b). */
const citedEntryLives = () => db.query(`INSERT INTO raw_content (id, user_id, content_type, content) VALUES ('00000000-0000-4000-8000-000000000101', $1, 'journal_entry', 'an earlier entry') ON CONFLICT (id) DO NOTHING`, [USER]);
const ask = (h: Harness, thread: string, message: string, user = USER) =>
  h.request('POST', `/v2/threads/${thread}/messages/${message}/reply`, {}, { ...auth(h, user), 'Idempotency-Key': message });

test('the reply is stored as a Retro message, never in raw_content; the brain gets the entry and the thread; N asks are one call', () => withDoors(async (h) => {
  await citedEntryLives();
  h.setAgent({ 'POST /conversation': brainOk() });
  await journal(h, 1, 'I slept badly again.', '2026-11-14T09:00:00.000Z');
  await journal(h, 2, 'Neighbours had a party.', '2026-11-14T09:01:00.000Z');
  const rawBefore = (await db.query(`SELECT 1 FROM raw_content WHERE user_id = $1`, [USER])).rows.length;
  const r = await ask(h, id(1), id(2));
  assert.equal(r.status, 200);
  const reply = ReplyResponse.parse(data(r)).reply!;
  assert.deepEqual([reply.role, reply.position, reply.replyTo, reply.text, reply.intent], ['retro', 3, id(2), 'Was it the late coffee again?', 'question']);
  assert.deepEqual(reply.used, [{ kind: 'entry', id: '00000000-0000-4000-8000-000000000101' }]);
  assert.ok(!JSON.stringify(r.body).includes('secret cut'));
  const calls = h.agentCalls.filter((c) => c.path === '/conversation');
  assert.equal(calls.length, 1);
  const sent = calls[0]!.body as { userId: string; text: string; rawContentId: string; thread: { id: string; beforePosition: number } };
  const entry = (await db.query<{ id: string }>(`SELECT id FROM raw_content WHERE metadata->>'client_entry_id' = $1`, [id(2)])).rows[0]!.id;
  assert.deepEqual([sent.userId, sent.text, sent.rawContentId, sent.thread.id, sent.thread.beforePosition], [USER, 'Neighbours had a party.', entry, id(1), 2]);
  assert.equal((await db.query(`SELECT 1 FROM raw_content WHERE user_id = $1`, [USER])).rows.length, rawBefore, 'Retro\'s words never become a raw_content row');
  assert.equal((await db.query(`SELECT 1 FROM raw_content WHERE content = 'Was it the late coffee again?'`)).rows.length, 0);
  for (let i = 0; i < 3; i++) assert.deepEqual(data(await ask(h, id(1), id(2))), data(r));
  assert.equal(h.agentCalls.filter((c) => c.path === '/conversation').length, 1, 'one brain call for four asks');
  // The thread now reads: two messages of yours, then Retro's reply.
  const g = GetResponse.parse(data(await h.request('GET', `/v2/threads/${id(1)}`, undefined, auth(h))));
  assert.deepEqual(g.messages.map((m) => [m.position, m.role, m.replyState ?? null]), [[1, 'person', 'none'], [2, 'person', 'done'], [3, 'retro', null]]);
  // Someone else asking about my message: not found, no brain call.
  const theirs = await ask(h, id(1), id(2), OTHER);
  assert.deepEqual([theirs.status, code(theirs.body)], [404, 'not_found']);
  assert.equal(h.agentCalls.filter((c) => c.path === '/conversation').length, 1);
}));

test('the reply\'s Idempotency-Key, when sent, must name the message', () => withDoors(async (h) => {
  await journal(h, 1, 'Just sending this.', '2026-11-14T09:00:00.000Z');
  const r = await h.request('POST', `/v2/threads/${id(1)}/messages/${id(1)}/reply`, {}, { ...auth(h), 'Idempotency-Key': id(2) });
  assert.deepEqual([r.status, code(r.body)], [400, 'invalid_request']);
  assert.equal(h.agentCalls.length, 0);
}));

test('H1: deleting M1 removes Retro\'s later reply R2 that quoted it, also from GET /v2/threads/:id', () => withDoors(async (h) => {
  await journal(h, 1, 'M1: I regret how I spoke to Sam.', '2026-11-14T09:00:00.000Z');
  await journal(h, 2, 'M2: anyway, long day.', '2026-11-14T09:01:00.000Z');
  const e1 = (await db.query<{ id: string }>(`SELECT id FROM raw_content WHERE metadata->>'client_entry_id' = $1`, [id(1)])).rows[0]!.id;
  // R2 answers M2 and cites M1 by its entry (the brain's thread citation, BR1 + review H1).
  h.setAgent({
    'POST /conversation': () => ({ status: 200, body: { intent: 'chat', reply: 'You said you regret how you spoke to Sam.', used: [{ kind: 'entry', id: e1 }] } }),
    [`POST /users/${USER}/entries/${e1}/forget`]: async () => { await db.query(`DELETE FROM raw_content WHERE id = $1`, [e1]); return { status: 200, body: { forgotten: true } }; },
  });
  const r2 = ReplyResponse.parse(data(await ask(h, id(1), id(2)))).reply!;
  assert.equal(r2.position, 3);
  const del = await h.request('DELETE', `/v2/entries/${e1}`, undefined, auth(h));
  assert.equal(del.status, 200);
  assert.equal((await db.query(`SELECT 1 FROM journal_messages WHERE role = 'retro'`)).rows.length, 0, 'R2 is gone');
  const g = GetResponse.parse(data(await h.request('GET', `/v2/threads/${id(1)}`, undefined, auth(h))));
  assert.deepEqual(g.messages.map((m) => [m.id, m.role]), [[id(2), 'person']], 'only M2 is left; R2 no longer served');
  assert.ok(!JSON.stringify(g).includes('Sam'));
  // A repeat of the delete (the phone never heard) still answers 200 and sweeps again harmlessly.
  assert.equal((await h.request('DELETE', `/v2/entries/${e1}`, undefined, auth(h))).status, 200);
}));

test('H1b: M1 deleted while the reply to M2 is in flight: R2 (citing M1) is never stored or served; M2 reads as silent', () => withDoors(async (h) => {
  await journal(h, 1, 'M1: I shouldn\'t have written that about Sam.', '2026-11-14T09:00:00.000Z');
  await journal(h, 2, 'M2: anyway, long day.', '2026-11-14T09:01:00.000Z');
  const e1 = (await db.query<{ id: string }>(`SELECT id FROM raw_content WHERE metadata->>'client_entry_id' = $1`, [id(1)])).rows[0]!.id;
  let deleted = 0;
  h.setAgent({
    // The brain is still writing R2 (it read M1 through thread_context) when the person deletes M1.
    'POST /conversation': async () => {
      const del = await h.request('DELETE', `/v2/entries/${e1}`, undefined, auth(h));
      deleted = del.status;
      return { status: 200, body: { intent: 'chat', reply: 'You said you shouldn\'t have written that about Sam.', used: [{ kind: 'entry', id: e1 }] } };
    },
    [`POST /users/${USER}/entries/${e1}/forget`]: async () => { await db.query(`DELETE FROM raw_content WHERE id = $1`, [e1]); return { status: 200, body: { forgotten: true } }; },
  });
  const r = await ask(h, id(1), id(2));
  assert.equal(deleted, 200, 'the delete landed while the reply was in flight');
  assert.equal(r.status, 200);
  assert.equal(ReplyResponse.parse(data(r)).reply, null, 'the reply comes back silent');
  assert.equal((await db.query(`SELECT 1 FROM journal_messages WHERE role = 'retro'`)).rows.length, 0, 'R2 is not stored');
  assert.equal((await db.query(`SELECT 1 FROM journal_messages WHERE text LIKE '%Sam%' OR used::text LIKE $1`, [`%${e1}%`])).rows.length, 0, 'nothing in journal_messages quotes M1');
  const g = GetResponse.parse(data(await h.request('GET', `/v2/threads/${id(1)}`, undefined, auth(h))));
  assert.deepEqual(g.messages.map((m) => [m.id, m.role, m.replyState ?? null]), [[id(2), 'person', 'silent']]);
  assert.ok(!JSON.stringify(g).includes('Sam'));
  // A repeat ask is answered from the stored state, with no second brain call.
  assert.equal(ReplyResponse.parse(data(await ask(h, id(1), id(2)))).reply, null);
  assert.equal(h.agentCalls.filter((c) => c.path === '/conversation').length, 1);
  // The brain's side (its conversation_turns copy) is refused by the brain itself: retrospect-agent
  // tests/conversation-thread.test.ts "H1b". Nothing in this database's turns quotes M1 either.
  assert.equal((await db.query(`SELECT 1 FROM conversation_turns WHERE text LIKE '%Sam%'`)).rows.length, 0);
}));

test('M1: a reply still being written is never saved as silent; after the brain\'s longest run it is', () => withDoors(async (h) => {
  await journal(h, 1, 'Is this still running?', '2026-11-14T09:00:00.000Z');
  const entry = (await db.query<{ id: string }>(`SELECT id FROM raw_content WHERE metadata->>'client_entry_id' = $1`, [id(1)])).rows[0]!.id;
  // The brain got the words (its person turn is written first) and the answer was lost.
  h.setAgent({ 'POST /conversation': async () => { await db.query(`INSERT INTO conversation_turns (user_id, role, text, raw_content_id, created_at) VALUES ($1, 'person', 'Is this still running?', $2, $3)`, [USER, entry, new Date(T0).toISOString()]); return { status: 503, body: {} }; } });
  assert.equal((await ask(h, id(1), id(1))).status, 502);
  const calls = () => h.agentCalls.filter((c) => c.path === '/conversation').length;
  const before = calls();
  // Past the 75 s claim but well inside the brain's run time: still running, not silent, no second call.
  h.clock.now = T0 + 120_000;
  const busy = await ask(h, id(1), id(1));
  assert.deepEqual([busy.status, code(busy.body)], [504, 'upstream_timeout']);
  const hint = (busy.body as { error: { retryAfterSeconds: number } }).error.retryAfterSeconds;
  assert.ok(hint > 0 && hint <= 20, 'B93: look again soon, so the reply is handed over soon after it lands');
  assert.equal(calls(), before);
  const state = async () => (await db.query<{ reply_state: string }>(`SELECT reply_state FROM journal_messages WHERE id = $1`, [id(1)])).rows[0]!.reply_state;
  assert.equal(await state(), 'pending', 'never marked silent while it may still be written');
  // The reply lands, stamped with its entry (BR1): the next ask returns it, no call.
  await db.query(`INSERT INTO conversation_turns (user_id, role, text, raw_content_id, created_at) VALUES ($1, 'companion', 'Yes, it finished.', $2, $3)`, [USER, entry, new Date(T0 + 130_000).toISOString()]);
  h.clock.now = T0 + 300_000;
  const r = ReplyResponse.parse(data(await ask(h, id(1), id(1)))).reply!;
  assert.equal(r.text, 'Yes, it finished.');
  assert.equal(calls(), before);
}));

test('M1: a turn with no reply past the brain\'s longest run is silent', () => withDoors(async (h) => {
  await journal(h, 1, 'Quiet one.', '2026-11-14T09:00:00.000Z');
  const entry = (await db.query<{ id: string }>(`SELECT id FROM raw_content WHERE metadata->>'client_entry_id' = $1`, [id(1)])).rows[0]!.id;
  h.setAgent({ 'POST /conversation': () => 'hang' });
  await ask(h, id(1), id(1));
  await db.query(`INSERT INTO conversation_turns (user_id, role, text, raw_content_id, created_at) VALUES ($1, 'person', 'Quiet one.', $2, $3)`, [USER, entry, new Date(T0).toISOString()]);
  h.clock.now = T0 + 400_000;
  assert.deepEqual(data(await ask(h, id(1), id(1))), { reply: null });
}));

test('L1: before migration 041 the thread doors answer upstream_unavailable, not internal', async () => {
  const missing = () => Promise.reject(new Error('thread_send failed (PGRST202)'));
  const notReady = { send: missing, tail: () => Promise.reject(new Error('journal_tail failed (PGRST202)')), list: () => Promise.reject(new Error('threads_list failed (42883)')), get: missing, replyBegin: missing, replyFinish: missing, replyForgetAttempt: missing, findLanded: missing };
  const h = await startHarness({ now: T0, threads: notReady as never, startIngest: () => undefined });
  try {
    const a = await journal(h, 1, 'hello there friend', '2026-11-14T09:00:00.000Z');
    assert.deepEqual([a.status, code(a.body)], [502, 'upstream_unavailable']);
    const l = await h.request('GET', '/v2/threads', undefined, auth(h));
    assert.deepEqual([l.status, code(l.body)], [502, 'upstream_unavailable']);
    assert.ok(!h.logLines.some((x) => x.includes('"code":"internal"')));
  } finally { await h.close(); }
});

test('a silent reply is null and stores nothing; a spend 429 resets so the next ask calls again', () => withDoors(async (h) => {
  await journal(h, 1, 'Just sending this.', '2026-11-14T09:00:00.000Z');
  h.setAgent({ 'POST /conversation': () => ({ status: 429, body: { error: 'spend_limited' } }) });
  const capped = await ask(h, id(1), id(1));
  assert.deepEqual([capped.status, code(capped.body)], [429, 'spend_limited']);
  h.setAgent({ 'POST /conversation': () => ({ status: 200, body: { intent: 'fyi', reply: '', used: [] } }) });
  const silent = await ask(h, id(1), id(1));
  assert.deepEqual(data(silent), { reply: null });
  assert.equal(h.agentCalls.filter((c) => c.path === '/conversation').length, 2);
  assert.equal((await db.query(`SELECT 1 FROM journal_messages WHERE role = 'retro'`)).rows.length, 0);
}));

test('L13: a brain 503 (thread unreadable, nothing written) gives the attempt back: the next ask calls again at once', () => withDoors(async (h) => {
  await journal(h, 1, 'Just sending this.', '2026-11-14T09:00:00.000Z');
  h.setAgent({ 'POST /conversation': () => ({ status: 503, body: { error: 'thread_context unavailable', code: 'thread_unreadable' } }) });
  const first = await ask(h, id(1), id(1));
  assert.equal(code(first.body), 'upstream_unavailable');
  h.setAgent({ 'POST /conversation': brainOk('Got it.') });
  await citedEntryLives();
  const second = await ask(h, id(1), id(1));
  assert.equal(second.status, 200, 'not held for the in-flight window');
  assert.equal(ReplyResponse.parse(data(second)).reply!.text, 'Got it.');
  assert.equal(h.agentCalls.filter((c) => c.path === '/conversation').length, 2);
}));

test('L13: a 503 after the brain\'s turn landed stays pending (the brain may still be writing)', () => withDoors(async (h) => {
  await journal(h, 1, 'Landed then 503.', '2026-11-14T09:00:00.000Z');
  const entry = (await db.query<{ id: string }>(`SELECT id FROM raw_content WHERE metadata->>'client_entry_id' = $1`, [id(1)])).rows[0]!.id;
  h.setAgent({ 'POST /conversation': async () => {
    await db.query(`INSERT INTO conversation_turns (user_id, role, text, raw_content_id, created_at) VALUES ($1, 'person', 'Landed then 503.', $2, $3)`, [USER, entry, new Date(T0).toISOString()]);
    return { status: 503, body: {} };
  } });
  await ask(h, id(1), id(1));
  const again = await ask(h, id(1), id(1));
  assert.equal(code(again.body), 'upstream_timeout', 'still in flight: no second call');
  assert.equal(h.agentCalls.filter((c) => c.path === '/conversation').length, 1);
}));

test('H2: a fact the reply cites is deleted by the brain\'s forget while the reply is in flight: stored as silent, never served', async () => {
  await db.exec(`CREATE TABLE IF NOT EXISTS assertions (id UUID PRIMARY KEY, user_id UUID NOT NULL)`);
  const fact = '40000000-0000-4000-8000-0000000000a1';
  try {
    await withDoors(async (h) => {
      await db.query(`INSERT INTO assertions VALUES ($1, $2) ON CONFLICT DO NOTHING`, [fact, USER]);
      await journal(h, 1, 'M1: Sam again.', '2026-11-14T09:00:00.000Z');
      await journal(h, 2, 'M2: anyway.', '2026-11-14T09:01:00.000Z');
      h.setAgent({ 'POST /conversation': async () => {
        await db.query(`DELETE FROM assertions WHERE id = $1`, [fact]); // forget_entry deleted the fact learned from M1
        return { status: 200, body: { intent: 'chat', reply: 'You feel bad about Sam.', used: [{ kind: 'fact', id: fact }] } };
      } });
      assert.equal(ReplyResponse.parse(data(await ask(h, id(1), id(2)))).reply, null);
      assert.equal((await db.query(`SELECT 1 FROM journal_messages WHERE role = 'retro'`)).rows.length, 0);
      const g = GetResponse.parse(data(await h.request('GET', `/v2/threads/${id(1)}`, undefined, auth(h))));
      assert.ok(!JSON.stringify(g).includes('Sam about') && !JSON.stringify(g).includes('feel bad'));
      assert.equal(g.messages.find((m) => m.id === id(2))!.replyState, 'silent');
    });
  } finally {
    await db.exec(`DROP TABLE IF EXISTS assertions`);
  }
});

test('M6: a brain reply citing a kind the app can\'t map (goal), or whose used isn\'t a list, is stored silent; nothing of it is served', () => withDoors(async (h) => {
  await citedEntryLives();
  for (const [n, used] of [[1, [{ kind: 'goal', id: 'g1' }, { kind: 'item', id: '00000000-0000-4000-8000-000000000101' }]], [2, { kind: 'goal', id: 'g1' }], [3, undefined]] as const) {
    await journal(h, n, `M${n}`, `2026-11-14T09:0${n}:00.000Z`);
    h.setAgent({ 'POST /conversation': () => ({ status: 200, body: { intent: 'chat', reply: 'Your goal to run a marathon.', ...(used === undefined ? {} : { used }) } }) });
    const r = await ask(h, id(1), id(n));
    assert.equal(r.status, 200);
    assert.equal(ReplyResponse.parse(data(r)).reply, null, `case ${n}: silent`);
  }
  assert.equal((await db.query(`SELECT 1 FROM journal_messages WHERE role = 'retro'`)).rows.length, 0);
  const g = GetResponse.parse(data(await h.request('GET', `/v2/threads/${id(1)}`, undefined, auth(h))));
  assert.ok(!JSON.stringify(g).includes('marathon'));
  assert.deepEqual(g.messages.map((m) => m.replyState), ['silent', 'silent', 'silent']);
}));

test('recovery after a lost answer finds the reply by entry id, not by text: two identical messages get their own replies', () => withDoors(async (h) => {
  await citedEntryLives();
  await journal(h, 1, 'same words', '2026-11-14T09:00:00.000Z');
  await journal(h, 2, 'same words', '2026-11-14T09:01:00.000Z');
  const entry = async (n: number) => (await db.query<{ id: string }>(`SELECT id FROM raw_content WHERE metadata->>'client_entry_id' = $1`, [id(n)])).rows[0]!.id;
  // The brain answered message 1 but the phone never heard; message 2 never landed.
  h.setAgent({ 'POST /conversation': () => 'hang' });
  const lost = await ask(h, id(1), id(2));
  assert.equal(code(lost.body), 'upstream_timeout');
  assert.equal((lost.body as { error: { retryAfterSeconds?: number } }).error.retryAfterSeconds, 20, 'B4: the timeout itself says when to look again');
  await db.query(`INSERT INTO conversation_turns (user_id, role, text, raw_content_id, created_at) VALUES ($1, 'person', 'same words', $2, $3), ($1, 'companion', 'the reply to message one', NULL, $4)`,
    [USER, await entry(1), new Date(T0).toISOString(), new Date(T0 + 1).toISOString()]);
  // Still in flight: the brain is not called again.
  const busy = await ask(h, id(1), id(2));
  assert.equal(code(busy.body), 'upstream_timeout');
  // Past the in-flight window: message 2's entry has no turn, so the brain is asked again (by entry id, the
  // same words under message 1's entry don't count as landed).
  h.clock.now = T0 + 80_000;
  h.setAgent({ 'POST /conversation': brainOk('the reply to message two') });
  const callsBefore = h.agentCalls.filter((c) => c.path === '/conversation').length;
  const two = ReplyResponse.parse(data(await ask(h, id(1), id(2)))).reply!;
  assert.equal(two.text, 'the reply to message two');
  assert.equal(h.agentCalls.filter((c) => c.path === '/conversation').length, callsBefore + 1);
}));

test('recovery: a stale attempt whose turn landed is answered from the brain\'s table with no call', () => withDoors(async (h) => {
  await journal(h, 1, 'Did the brain hear this?', '2026-11-14T09:00:00.000Z');
  const entry = (await db.query<{ id: string }>(`SELECT id FROM raw_content WHERE metadata->>'client_entry_id' = $1`, [id(1)])).rows[0]!.id;
  h.setAgent({ 'POST /conversation': () => 'hang' });
  await ask(h, id(1), id(1));
  await db.query(`INSERT INTO conversation_turns (user_id, role, text, raw_content_id, created_at) VALUES ($1, 'person', 'Did the brain hear this?', $2, $3), ($1, 'companion', 'It did.', $2, $4)`,
    [USER, entry, new Date(T0).toISOString(), new Date(T0 + 1).toISOString()]);
  h.clock.now = T0 + 80_000;
  const calls = h.agentCalls.filter((c) => c.path === '/conversation').length;
  const r = ReplyResponse.parse(data(await ask(h, id(1), id(1)))).reply!;
  assert.equal(r.text, 'It did.');
  assert.equal(h.agentCalls.filter((c) => c.path === '/conversation').length, calls, 'no second brain call');
}));

// ── The door suite ──────────────────────────────────────────────────────────

const SUITE_THREAD = id(900);
const suiteMessage = { clientMessageId: id(901), kind: 'typed', text: 'A suite message.', createdAt: '2026-11-14T09:00:00.000Z' };
async function seedSuite(): Promise<void> {
  await reset();
  await store().send({
    userId: USER, threadId: SUITE_THREAD, messageId: id(901), contentType: 'journal_entry', text: 'A suite message.', contentDateIso: '2026-11-14T09:00:00.000Z',
    requestHash: (await import('../src/services/content-insert.js')).requestHash('journal_entry', 'A suite message.'), appVersion: null, zone: null, nowIso: new Date(T0).toISOString(),
    clientSeq: null, origin: 'journal', extra: null, types: ['journal_entry'], breakInfo: { reason: 'first', detail: {} },
  });
  await store().send({
    userId: OTHER, threadId: id(950), messageId: id(951), contentType: 'journal_entry', text: 'theirs', contentDateIso: '2026-11-14T09:00:00.000Z',
    requestHash: 'h', appVersion: null, zone: null, nowIso: new Date(T0).toISOString(), clientSeq: null, origin: 'journal', extra: null, types: ['journal_entry'], breakInfo: null,
  });
}
const suiteStores = () => ({ threads: store(), startIngest: () => undefined });

doorSuite({
  method: 'POST', path: '/v2/journal/messages', bucket: 'write', now: T0,
  validBody: suiteMessage, headers: { 'Idempotency-Key': id(901) },
  invalid: { body: { ...suiteMessage, userId: OTHER } },
  setup: () => seedSuite(),
  expect: (_u, d) => SendResponse.parse(d),
  stores: suiteStores,
});

doorSuite({
  method: 'POST', path: `/v2/threads/${SUITE_THREAD}/messages`, bucket: 'write', now: T0,
  validBody: suiteMessage, headers: { 'Idempotency-Key': id(901) },
  invalid: { body: { ...suiteMessage, kind: 'conversation' } },
  pathFor: (u) => (u === USER ? `/v2/threads/${SUITE_THREAD}/messages` : `/v2/threads/${id(960)}/messages`),
  setup: () => seedSuite(),
  expect: (_u, d) => SendResponse.parse(d),
  stores: suiteStores,
});

doorSuite({
  method: 'GET', path: '/v2/threads', bucket: 'read', now: T0,
  invalid: { query: 'userId=someone' },
  setup: () => seedSuite(),
  expect: (_u, d) => ListResponse.parse(d),
  stores: suiteStores,
});

doorSuite({
  method: 'GET', path: `/v2/threads/${SUITE_THREAD}`, bucket: 'read', now: T0,
  invalid: { query: 'limit=abc' },
  otherUsersThing: () => `/v2/threads/${id(950)}`,
  pathFor: (u) => (u === USER ? `/v2/threads/${SUITE_THREAD}` : `/v2/threads/${id(950)}`),
  setup: () => seedSuite(),
  expect: (_u, d) => GetResponse.parse(d),
  stores: suiteStores,
});

doorSuite({
  method: 'POST', path: `/v2/threads/${SUITE_THREAD}/messages/${id(901)}/reply`, bucket: 'expensive', now: T0,
  validBody: {},
  invalid: { body: { text: 'no body allowed' } },
  agent: { route: 'POST /conversation', ok: brainOk() },
  otherUsersThing: () => `/v2/threads/${id(950)}/messages/${id(951)}/reply`,
  pathFor: (u) => (u === USER ? `/v2/threads/${SUITE_THREAD}/messages/${id(901)}/reply` : `/v2/threads/${id(950)}/messages/${id(951)}/reply`),
  setup: () => seedSuite(),
  expect: (_u, d) => ReplyResponse.parse(d),
  stores: suiteStores,
  agentTimer: quickTimer,
});

// ── PR #407 review ──────────────────────────────────────────────────────────

test('Retro\'s late reply never moves the journal\'s tail: the next message is judged against the thread of the person\'s latest message', async () => {
  const fake = fakeModels(0.9, 'new');
  await withDoors(async (h) => {
    // 1. Message 1 goes into thread X; Retro starts thinking.
    await journal(h, 1, 'Writing my talk for the meetup.', '2026-11-14T09:00:00.000Z');
    // 2. Message 2 breaks on topic and starts thread Y.
    const two = data<Sent>(await journal(h, 2, 'My sister just told me she is pregnant!', '2026-11-14T09:00:05.000Z'));
    assert.deepEqual([two.thread.id, two.thread.break.reason], [id(2), 'topic']);
    // 3. Retro's reply to message 1 is saved later: X's last activity is now after Y's.
    h.clock.now = T0 + 200_000;
    h.setAgent({ 'POST /conversation': () => ({ status: 200, body: { intent: 'chat', reply: 'Good luck with the talk.', used: [] } }) });
    assert.equal(ReplyResponse.parse(data(await ask(h, id(1), id(1)))).reply?.text, 'Good luck with the talk.');
    const activity = (await db.query<{ id: string }>(`SELECT id FROM journal_threads ORDER BY last_activity_at DESC LIMIT 1`)).rows[0]!.id;
    assert.equal(activity, id(1), 'the reply did bump the old thread');
    // 4. Message 3 (short: never breaks) lands in Y, the thread of the person's latest message.
    const three = data<Sent>(await journal(h, 3, 'so happy', '2026-11-14T09:04:00.000Z'));
    assert.deepEqual([three.thread.id, three.message.position], [id(2), 2]);
  }, { models: fake.models });
});

test('the thread choice is redone when the tail moved between the read and the write (two sends in flight)', async () => {
  let other: Promise<unknown> | null = null;
  let hRef: Harness | null = null;
  const calls = { embed: 0 };
  const models: BreakModels = {
    // While message 2's topic check runs, message 3 (another device) lands and breaks into its own thread.
    async embed() {
      calls.embed += 1;
      if (calls.embed === 1) { other = journal(hRef!, 3, 'Six hours later, a new day.', '2026-11-14T08:00:01.000Z'); await other; }
      return [[1, 0], [1, 0]];
    },
    async judge() { return 'same'; },
  };
  await withDoors(async (h) => {
    hRef = h;
    await journal(h, 1, 'Writing my talk for the meetup.', '2026-11-14T02:00:00.000Z');
    const two = data<Sent>(await journal(h, 2, 'Still writing the talk, slides next.', '2026-11-14T07:59:00.000Z'));
    assert.ok(other, 'the other send ran inside the first one\'s topic check');
    assert.deepEqual([two.thread.id, two.message.position], [id(3), 2], 'decided again against the new tail: it joins the thread that began meanwhile, never the one that ended before it');
  }, { models });
});

test('an older brain\'s unstamped reply is never taken as this message\'s: interleaved turns from two entries', () => withDoors(async (h) => {
  await journal(h, 1, 'Question A about the talk?', '2026-11-14T09:00:00.000Z');
  await journal(h, 2, 'Question B about the talk?', '2026-11-14T09:00:10.000Z');
  const entryOf = async (n: number) => (await db.query<{ id: string }>(`SELECT id FROM raw_content WHERE metadata->>'client_entry_id' = $1`, [id(n)])).rows[0]!.id;
  const [a, b] = [await entryOf(1), await entryOf(2)];
  const at = (ms: number) => new Date(T0 + ms).toISOString();
  // person A, person B, then the reply to A with no stamp (a brain from before BR1).
  await db.query(`INSERT INTO conversation_turns (user_id, role, text, raw_content_id, created_at) VALUES ($1,'person','Question A about the talk?',$2,$3), ($1,'person','Question B about the talk?',$4,$5), ($1,'companion','Answer to A.',NULL,$6)`, [USER, a, at(0), b, at(1000), at(2000)]);
  const s = store();
  const landedB = await s.findLanded({ userId: USER, entryId: b, sinceIso: at(0), nowIso: at(5000) });
  assert.equal(landedB.state, 'running', 'A\'s reply is not B\'s');
  assert.equal((await s.findLanded({ userId: USER, entryId: b, sinceIso: at(0), nowIso: at(400_000) })).state, 'silent');
  await db.query(`INSERT INTO conversation_turns (user_id, role, text, raw_content_id, created_at) VALUES ($1,'companion','Answer to B.',$2,$3)`, [USER, b, at(3000)]);
  const stamped = await s.findLanded({ userId: USER, entryId: b, sinceIso: at(0), nowIso: at(5000) });
  assert.deepEqual(stamped, { state: 'replied', companion: { text: 'Answer to B.', used: stamped.state === 'replied' ? stamped.companion.used : null } });
}));

test('a person\'s message carries its entry id (what DELETE /v2/entries/:id takes)', () => withDoors(async (h) => {
  const sent = data<Sent & { message: { entryId?: string } }>(await journal(h, 1, 'Delete me tomorrow.', '2026-11-14T09:00:00.000Z'));
  const entry = (await db.query<{ id: string }>(`SELECT id FROM raw_content WHERE metadata->>'client_entry_id' = $1`, [id(1)])).rows[0]!.id;
  assert.equal(sent.message.entryId, entry);
}));
