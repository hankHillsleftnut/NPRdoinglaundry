/**
 * BE.conversation: `POST /v2/conversation` (contract 02 §2), against a real
 * Postgres (PGlite: migration 031 and the brain's `conversation_turns`) and the
 * harness's scripted brain.
 *   (a) no double send: the same key twice is one brain call and identical bodies;
 *   (b) no lost words: a timeout after the brain saved the words is answered from
 *       `conversation_turns` with zero further calls; a timeout before is one more call;
 *   (c) cross-person: another person's send of the same key is their own fresh send;
 *       the brain only receives the token's person; a body `userId` is refused;
 *   (d) key and body id must match, a missing key is refused, the same key with other
 *       text is a mismatch with no brain call;
 *   (e) the brain's spend 429 is `spend_limited` and the retry calls again; `cut` and
 *       the person's text never reach a response or the table;
 *   (f) the door suite.
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test, { before } from 'node:test';
import { doorSuite } from './support/door-suite.js';
import { startHarness, type Harness } from './support/harness.js';
import { asServiceRole, freshDatabase, type PGlite } from './support/database.js';
import { createAgentConversationTables, insertTurn, pgliteConversation } from './support/pglite-conversation.js';
import { supabaseConversationStore } from '../src/conversation/store.js';

const FIXTURES = join(__dirname, '..', '..', 'docs', 'team', 'contracts', 'fixtures', '02');
const fixture = (name: string) => JSON.parse(readFileSync(join(FIXTURES, name), 'utf8')) as { data: unknown };
const request = JSON.parse(readFileSync(join(FIXTURES, 'conversation.request.json'), 'utf8')) as { text: string; clientTurnId: string; createdAt: string };

const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const ENTRY = '00000000-0000-4000-8000-000000000101';
const PATTERN = '00000000-0000-4000-8000-000000000b01';
const KEY = request.clientTurnId;
const CUT = 'a sentence the guard removed';

let db: PGlite;
before(async () => {
  db = await freshDatabase();
  await createAgentConversationTables(db);
  for (const id of [USER, OTHER]) await db.query(`INSERT INTO users (id, apple_user_id, access) VALUES ($1, $2, 'member')`, [id, `apple-${id}`]);
});
const store = () => supabaseConversationStore(pgliteConversation(db, (fn) => asServiceRole(db, fn)));
const reset = async (): Promise<void> => { await db.exec('DELETE FROM conversation_sends; DELETE FROM conversation_turns;'); };

/** Every agent timeout fires within 1.5 s: the door's 60 s never passes in a test. */
const quickTimer = (fire: () => void, ms: number) => {
  const t = setTimeout(fire, Math.min(ms, 1500));
  return () => clearTimeout(t);
};

/** What the brain answers (the shape of its POST /conversation): `cut` and a cost field must never come through. */
const brainReply = () => ({
  status: 200,
  body: {
    intent: 'question', reply: "you've written about dreading appointments before the day itself, not after.", cut: [{ sentence: CUT, reason: 'unsupported' }], usage: { inputTokens: 9, outputTokens: 9 },
    used: [{ kind: 'item', id: ENTRY }, { kind: 'pattern', id: PATTERN }, { kind: 'secret_kind', id: 'x' }, { kind: 'item', id: ENTRY }],
  },
});

const code = (body: unknown) => (body as { error?: { code?: string } }).error?.code;
const brainCalls = (h: Harness) => h.agentCalls.filter((c) => c.path === '/conversation');
const send = (h: Harness, userId = USER, body: Record<string, unknown> = request, key: string | null = (body.clientTurnId as string)) =>
  h.request('POST', '/v2/conversation', body, { Authorization: `Bearer ${h.asUser(userId)}`, ...(key === null ? {} : { 'Idempotency-Key': key }) });

async function withDoor(fn: (h: Harness) => Promise<void>, opts: { quick?: boolean } = {}): Promise<void> {
  await reset();
  const h = await startHarness({ conversation: store(), ...(opts.quick ? { agentTimer: quickTimer } : {}) });
  try {
    await fn(h);
  } finally {
    await h.close();
  }
}

// ── (f) The door suite ───────────────────────────────────────────────────────

doorSuite({
  method: 'POST', path: '/v2/conversation', bucket: 'expensive',
  validBody: request,
  invalid: { body: { ...request, userId: OTHER } },
  headers: { 'Idempotency-Key': KEY },
  agent: { route: 'POST /conversation', ok: brainReply },
  setup: () => reset(),
  expect: () => fixture('conversation.response.json').data,
  stores: () => ({ conversation: store() }),
  agentTimer: quickTimer,
});

// ── (a) No double send ───────────────────────────────────────────────────────

test('(a) the same key twice is one brain call and the same body', () => withDoor(async (h) => {
  h.setAgent({ 'POST /conversation': brainReply });
  const first = await send(h);
  const second = await send(h);
  assert.equal(first.status, 200);
  assert.equal(second.status, 200);
  assert.deepEqual(second.body, first.body);
  assert.deepEqual(first.body, fixture('conversation.response.json'));
  assert.equal(brainCalls(h).length, 1, 'the brain was asked once');
  assert.deepEqual(brainCalls(h)[0]!.body, { userId: USER, text: request.text });
  // The key is compared lowercased: an upper-case retry is the same send.
  const loud = await send(h, USER, { ...request, clientTurnId: KEY.toUpperCase() }, KEY.toUpperCase());
  assert.deepEqual(loud.body, first.body);
  assert.equal(brainCalls(h).length, 1);
}));

test('(a) H1: a journal entry\'s words name the entry, so the brain saves no copy and stamps the turns with it', () => withDoor(async (h) => {
  h.setAgent({ 'POST /conversation': brainReply });
  const first = await send(h, USER, { ...request, entryId: ENTRY.toUpperCase() });
  assert.equal(first.status, 200);
  assert.deepEqual(brainCalls(h)[0]!.body, { userId: USER, text: request.text, rawContentId: ENTRY }, 'the entry id goes through, lowercased');
  // Not part of the fingerprint: the same send again (with or without the id) is the stored reply, no second call.
  assert.deepEqual((await send(h, USER, request)).body, first.body);
  assert.equal(brainCalls(h).length, 1);
  const bad = await send(h, USER, { ...request, clientTurnId: '00000000-0000-4000-8000-0000000000aa', entryId: 'not-a-uuid' }, '00000000-0000-4000-8000-0000000000aa');
  assert.equal(code(bad.body), 'invalid_request');
}));

test('(a) a silent reply is a reply: empty text, stored, replayed', () => withDoor(async (h) => {
  h.setAgent({ 'POST /conversation': () => ({ status: 200, body: { intent: 'fyi', reply: '', cut: [], used: [] } }) });
  const first = await send(h);
  const second = await send(h);
  assert.deepEqual(first.body, fixture('conversation.response.silent.json'));
  assert.deepEqual(second.body, first.body);
  assert.equal(brainCalls(h).length, 1);
}));

// ── (b) No lost words ────────────────────────────────────────────────────────

const at = (h: Harness, plusMs = 0) => new Date(h.clock.now + plusMs).toISOString();

test('(b) a timeout after the brain saved the words: the retry answers from conversation_turns, zero more calls', () => withDoor(async (h) => {
  h.setAgent({
    'POST /conversation': async () => {
      // The brain saved the person's turn and its own reply, then the answer was lost.
      await insertTurn(db, { userId: USER, role: 'person', text: request.text, at: at(h) });
      await insertTurn(db, { userId: USER, role: 'companion', text: 'it comes before the day.', at: at(h, 1), used: [{ kind: 'said_today', id: '2026-10-21T13:00:00.000Z' }, { kind: 'mystery', id: 'q' }] });
      return 'hang' as const;
    },
  });
  const lost = await send(h);
  assert.equal(lost.status, 504);
  assert.equal(code(lost.body), 'upstream_timeout');
  assert.equal(brainCalls(h).length, 1);

  // Still in flight by the clock: told to wait, brain not called.
  h.clock.now += 30_000;
  const early = await send(h);
  assert.equal(early.status, 504);
  assert.ok(((early.body as { error: { retryAfterSeconds?: number } }).error.retryAfterSeconds ?? 0) > 0);
  assert.equal(brainCalls(h).length, 1);

  h.clock.now += 60_000;
  const retry = await send(h);
  assert.equal(retry.status, 200);
  assert.deepEqual((retry.body as { data: unknown }).data, { reply: { text: 'it comes before the day.', intent: 'chat', used: [{ kind: 'turn', id: '2026-10-21T13:00:00.000Z' }] } });
  assert.equal(brainCalls(h).length, 1, 'zero further brain calls');
  // And it is done: a third send is the stored reply.
  assert.deepEqual((await send(h)).body, retry.body);
  assert.equal(brainCalls(h).length, 1);
}, { quick: true }));

test('(b) the words landed but no reply followed: a silent reply, zero more calls', () => withDoor(async (h) => {
  h.setAgent({ 'POST /conversation': async () => { await insertTurn(db, { userId: USER, role: 'person', text: request.text, at: at(h) }); return 'hang' as const; } });
  assert.equal((await send(h)).status, 504);
  h.clock.now += 90_000;
  const retry = await send(h);
  assert.equal(retry.status, 200);
  assert.deepEqual(retry.body, fixture('conversation.response.silent.json'));
  assert.equal(brainCalls(h).length, 1);
}, { quick: true }));

test('(b) a timeout before the brain wrote anything: the retry calls the brain exactly once more', () => withDoor(async (h) => {
  h.setAgent({ 'POST /conversation': () => 'hang' });
  assert.equal((await send(h)).status, 504);
  h.clock.now += 90_000;
  h.setAgent({ 'POST /conversation': brainReply });
  const retry = await send(h);
  assert.equal(retry.status, 200);
  assert.equal(brainCalls(h).length, 2);
  assert.equal((await send(h)).status, 200);
  assert.equal(brainCalls(h).length, 2, 'and then it is done');
}, { quick: true }));

test('(b) the same words said earlier today are not mistaken for this send', () => withDoor(async (h) => {
  // An earlier send of identical words (before this attempt began, beyond the clock slack) must not answer this one.
  await insertTurn(db, { userId: USER, role: 'person', text: request.text, at: at(h, -3_600_000) });
  await insertTurn(db, { userId: USER, role: 'companion', text: 'old reply', at: at(h, -3_599_999) });
  h.setAgent({ 'POST /conversation': () => 'hang' });
  assert.equal((await send(h)).status, 504);
  h.clock.now += 90_000;
  h.setAgent({ 'POST /conversation': brainReply });
  const retry = await send(h);
  assert.equal(retry.status, 200);
  assert.notEqual(JSON.stringify(retry.body).includes('old reply'), true);
  assert.equal(brainCalls(h).length, 2);
}, { quick: true }));

// ── (c) Cross-person ─────────────────────────────────────────────────────────

test('(c) another person sending the same clientTurnId gets their own send, never the first person\'s reply', () => withDoor(async (h) => {
  h.setAgent({ 'POST /conversation': (body) => ({ status: 200, body: { intent: 'chat', reply: `for ${(body as { userId: string }).userId.slice(0, 4)}`, cut: [], used: [] } }) });
  const mine = await send(h, USER);
  const theirs = await send(h, OTHER, { ...request, text: 'something else entirely' });
  assert.equal((mine.body as { data: { reply: { text: string } } }).data.reply.text, 'for 1111');
  assert.equal((theirs.body as { data: { reply: { text: string } } }).data.reply.text, 'for 2222');
  assert.deepEqual(brainCalls(h).map((c) => (c.body as { userId: string }).userId), [USER, OTHER], 'the brain only ever receives the token\'s person');
}));

test('(c) a userId in the body is invalid_request and the brain is not called', () => withDoor(async (h) => {
  h.setAgent({ 'POST /conversation': brainReply });
  const res = await send(h, USER, { ...request, userId: OTHER });
  assert.equal(res.status, 400);
  assert.equal(code(res.body), 'invalid_request');
  assert.equal(brainCalls(h).length, 0);
}));

test('(c) recovery looks only at the caller\'s own turns', () => withDoor(async (h) => {
  // Another person said the very same words in the same window; they are not this person's landed turn.
  await insertTurn(db, { userId: OTHER, role: 'person', text: request.text, at: at(h) });
  await insertTurn(db, { userId: OTHER, role: 'companion', text: 'a reply for the other person', at: at(h, 1) });
  h.setAgent({ 'POST /conversation': () => 'hang' });
  assert.equal((await send(h)).status, 504);
  h.clock.now += 90_000;
  h.setAgent({ 'POST /conversation': brainReply });
  const retry = await send(h);
  assert.equal(retry.status, 200);
  assert.equal(JSON.stringify(retry.body).includes('other person'), false);
  assert.equal(brainCalls(h).length, 2);
}, { quick: true }));

// ── (d) Key and body ─────────────────────────────────────────────────────────

test('(d) a key that is not the body id, or no key, is invalid_request with no brain call', () => withDoor(async (h) => {
  h.setAgent({ 'POST /conversation': brainReply });
  const wrong = await send(h, USER, request, '00000000-0000-4000-8000-000000000a02');
  const none = await send(h, USER, request, null);
  for (const res of [wrong, none]) {
    assert.equal(res.status, 400);
    assert.equal(code(res.body), 'invalid_request');
  }
  assert.equal(brainCalls(h).length, 0);
  assert.equal((await db.query('SELECT 1 FROM conversation_sends')).rows.length, 0, 'nothing was stored');
}));

test('(d) the same key with other text is idempotency_mismatch and the brain is not called', () => withDoor(async (h) => {
  h.setAgent({ 'POST /conversation': brainReply });
  assert.equal((await send(h)).status, 200);
  const changed = await send(h, USER, { ...request, text: `${request.text} (edited)` });
  assert.equal(changed.status, 409);
  assert.equal(code(changed.body), 'idempotency_mismatch');
  assert.equal(brainCalls(h).length, 1);
  // Surrounding spaces are not a change; createdAt is not part of the fingerprint.
  const same = await send(h, USER, { ...request, text: `  ${request.text}  `, createdAt: '2026-10-21T15:41:00.000Z' });
  assert.equal(same.status, 200);
  assert.equal(brainCalls(h).length, 1);
}));

test('(d) text is 1-4,000 after trimming; createdAt needs a Z', () => withDoor(async (h) => {
  h.setAgent({ 'POST /conversation': brainReply });
  for (const text of ['   ', 'x'.repeat(4001)]) assert.equal((await send(h, USER, { ...request, text })).status, 400);
  assert.equal((await send(h, USER, { ...request, createdAt: '2026-10-21T15:40:02+02:00' })).status, 400);
  assert.equal((await send(h, USER, { ...request, text: 'x'.repeat(4000) })).status, 200);
}));

// ── (e) Spend, and what never leaves ─────────────────────────────────────────

test('(e) the brain\'s spend 429 is spend_limited, the attempt is forgotten, the next retry calls again', () => withDoor(async (h) => {
  h.setAgent({ 'POST /conversation': () => ({ status: 429, body: { error: 'spend cap', spentUsd: 5 } }) });
  const refused = await send(h);
  assert.equal(refused.status, 429);
  assert.equal(code(refused.body), 'spend_limited');
  assert.ok(((refused.body as { error: { retryAfterSeconds?: number } }).error.retryAfterSeconds ?? 0) > 0);
  assert.equal((await db.query('SELECT 1 FROM conversation_sends')).rows.length, 0, 'the row is removed');
  h.setAgent({ 'POST /conversation': brainReply });
  assert.equal((await send(h)).status, 200);
  assert.equal(brainCalls(h).length, 2);
}));

test('(e) a brain 400 forgets the attempt; a 5xx keeps it pending', () => withDoor(async (h) => {
  h.setAgent({ 'POST /conversation': () => ({ status: 400, body: { error: 'userId and text required' } }) });
  assert.equal((await send(h)).status, 400);
  assert.equal((await db.query('SELECT 1 FROM conversation_sends')).rows.length, 0);
  h.setAgent({ 'POST /conversation': () => ({ status: 500, body: { error: 'relation "x" does not exist' } }) });
  const down = await send(h);
  assert.equal(down.status, 502);
  assert.equal(JSON.stringify(down.body).includes('relation'), false);
  assert.equal((await db.query('SELECT state FROM conversation_sends')).rows.length, 1, 'it may have written: resolved from the database later');
}));

test('(e) cut never leaves the backend, and the table holds no text', () => withDoor(async (h) => {
  h.setAgent({ 'POST /conversation': brainReply });
  const bodies = [(await send(h)).body, (await send(h)).body];
  for (const body of bodies) {
    const text = JSON.stringify(body);
    assert.equal(/"cut"/.test(text), false, 'no cut field');
    assert.equal(text.includes(CUT), false, 'no cut sentence');
    assert.equal(/usage|inputTokens/.test(text), false, 'no cost fields');
  }
  // The stored row: a hash, the reply the app got, no person's text, no cut.
  const rows = (await db.query<Record<string, unknown>>('SELECT * FROM conversation_sends')).rows;
  assert.equal(rows.length, 1);
  const stored = JSON.stringify(rows);
  assert.equal(stored.includes(request.text), false, 'the person\'s words are not stored');
  assert.equal(stored.includes(CUT), false);
  const columns = (await db.query<{ column_name: string }>(`SELECT column_name FROM information_schema.columns WHERE table_name = 'conversation_sends'`)).rows.map((r) => r.column_name).sort();
  assert.deepEqual(columns, ['client_turn_id', 'finished_at', 'reply', 'started_at', 'state', 'text_hash', 'user_id']);
  // used: the brain's kinds renamed, the unknown one dropped, no duplicates.
  assert.deepEqual((bodies[0] as { data: { reply: { used: unknown } } }).data.reply.used, [{ kind: 'entry', id: ENTRY }, { kind: 'pattern', id: PATTERN }]);
}));
