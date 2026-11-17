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
import { LOOKUP_FAILED_LOG, PENDING_REFUSALS_MAX, REPLY_POLL_SECONDS, pollAfterSeconds } from '../src/conversation/doors.js';
import { BRAIN_MAX_RUN_SECONDS, BRAIN_REPLY_DEADLINE_SECONDS } from '../src/threads/store.js';
import { supabaseConversationStore, type ConversationStore } from '../src/conversation/store.js';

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
const reset = async (): Promise<void> => { await db.exec('DELETE FROM conversation_sends; DELETE FROM conversation_turns; DELETE FROM entry_tombstones; DELETE FROM raw_content;'); };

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

async function withDoor(fn: (h: Harness) => Promise<void>, opts: { quick?: boolean; conversation?: ConversationStore } = {}): Promise<void> {
  await reset();
  const h = await startHarness({ conversation: opts.conversation ?? store(), ...(opts.quick ? { agentTimer: quickTimer } : {}) });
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
  assert.deepEqual(brainCalls(h)[0]!.body, { userId: USER, text: request.text, rawContentId: ENTRY, clientTurnId: KEY }, 'the entry id and client key go through, lowercased');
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

// F358: the brain acknowledges a journal entry in its own words (intent fyi, text not empty) and answers a
// question; this door adds nothing and removes nothing. No fixed "got it." / "kept." line exists on the server:
// whatever the brain says for each intent is what the app receives, and what a retry replays.
test('(a) F358: an acknowledgement, an answer and a correction each reach the app word for word, under their intent', () => withDoor(async (h) => {
  const said = {
    fyi: 'that walk with your dad sounds like it mattered. it is in today.',
    question: 'you mentioned the lease twice this week: it ends on the 30th.',
    correction: 'fixed: your sister is maya, not mia.',
    chat: 'morning. i am here.',
  } as const;
  let n = 0;
  for (const intent of ['fyi', 'question', 'correction', 'chat'] as const) {
    const key = `00000000-0000-4000-8000-0000000f358${n++}`;
    h.setAgent({ 'POST /conversation': () => ({ status: 200, body: { intent, reply: said[intent], cut: [], used: [] } }) });
    const first = await send(h, USER, { ...request, clientTurnId: key }, key);
    assert.equal(first.status, 200);
    assert.deepEqual((first.body as { data: unknown }).data, { reply: { text: said[intent], intent, used: [] } });
    assert.deepEqual((await send(h, USER, { ...request, clientTurnId: key }, key)).body, first.body, 'a retry replays the same words');
  }
  assert.equal(brainCalls(h).length, 4);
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

test('(b) the words landed but no reply followed: a silent reply once the brain can no longer be writing, zero more calls', () => withDoor(async (h) => {
  h.setAgent({ 'POST /conversation': async () => { await insertTurn(db, { userId: USER, role: 'person', text: request.text, at: at(h) }); return 'hang' as const; } });
  assert.equal((await send(h)).status, 504);
  h.clock.now += BRAIN_MAX_RUN_SECONDS * 1000;
  const retry = await send(h);
  assert.equal(retry.status, 200);
  assert.deepEqual(retry.body, fixture('conversation.response.silent.json'));
  assert.equal(brainCalls(h).length, 1);
}, { quick: true }));

test('B93: a reply the brain takes 61 to 240 s over is never called silent: the retry waits, then hands over the reply, one brain call', () => withDoor(async (h) => {
  assert.ok(BRAIN_MAX_RUN_SECONDS > BRAIN_REPLY_DEADLINE_SECONDS, 'silence is only decided after the brain\'s own limit');
  assert.equal(BRAIN_REPLY_DEADLINE_SECONDS, 240, 'the brain\'s CONVERSE_DEADLINE_MS (retrospect-agent src/conversation/reply.ts); move both together');
  const started = h.clock.now;
  // The brain has the words (its person turn is written first) and is still writing when this door stops listening.
  h.setAgent({ 'POST /conversation': async () => { await insertTurn(db, { userId: USER, role: 'person', text: request.text, at: at(h) }); return 'hang' as const; } });
  assert.equal((await send(h)).status, 504);
  for (const seconds of [80, 120, 235, 299]) {
    h.clock.now = started + seconds * 1000;
    const busy = await send(h);
    assert.deepEqual([busy.status, code(busy.body)], [504, 'upstream_timeout'], `still running at ${seconds} s`);
    const hint = (busy.body as { error: { retryAfterSeconds?: number } }).error.retryAfterSeconds ?? 0;
    assert.ok(hint >= 1 && hint <= REPLY_POLL_SECONDS, `look again soon (${hint} s), not at the far end of the brain's limit`);
    assert.equal(await sendState(), 'pending', 'never stored silent while the reply may still be written');
  }
  assert.equal(pollAfterSeconds(1.2), 2);
  assert.equal(pollAfterSeconds(500), REPLY_POLL_SECONDS);
  // The reply lands at 239 s by the brain's clock; the next ask returns it.
  await insertTurn(db, { userId: USER, role: 'companion', text: 'a slow, real reply', at: at(h, -60_000) });
  const retry = await send(h);
  assert.equal(retry.status, 200);
  assert.equal((retry.body as { data: { reply: { text: string } } }).data.reply.text, 'a slow, real reply');
  assert.equal(brainCalls(h).length, 1, 'the brain was asked once');
  assert.equal(await sendState(), 'done');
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
  assert.deepEqual(columns, ['client_turn_id', 'finished_at', 'refusals', 'reply', 'started_at', 'state', 'text_hash', 'user_id']);
  // used: the brain's kinds renamed, the unknown one dropped, no duplicates.
  assert.deepEqual((bodies[0] as { data: { reply: { used: unknown } } }).data.reply.used, [{ kind: 'entry', id: ENTRY }, { kind: 'pattern', id: PATTERN }]);
}));


// ── Brain165 exact-key completion recovery ──────────────────────────────────

const SECOND_ENTRY = '00000000-0000-4000-8000-000000000102';
const SECOND_KEY = '00000000-0000-4000-8000-000000000a02';

async function putRecoveryEntry(id = ENTRY, userId = USER): Promise<void> {
  await db.query(
    `INSERT INTO raw_content (id, user_id, content_type, content, content_date, metadata, processing_status)
     VALUES ($1, $2, 'entry', $3, '2026-10-21T13:00:00Z', '{}'::jsonb, 'pending')`,
    [id, userId, request.text],
  );
}

async function recoveryTurn(input: {
  userId?: string; role: 'person' | 'companion'; text?: string; at: string; rawContentId?: string | null;
  clientTurnId?: string | null; replyState?: 'pending' | 'complete' | null; replyTurnId?: string | null; used?: unknown;
}): Promise<string> {
  const { rows } = await db.query<{ id: string }>(
    `INSERT INTO conversation_turns (user_id, role, text, created_at, raw_content_id, client_turn_id, reply_state, reply_turn_id, used)
     VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9::jsonb) RETURNING id`,
    [input.userId ?? USER, input.role, input.text ?? request.text, input.at, input.rawContentId ?? null,
      input.clientTurnId ?? null, input.replyState ?? null, input.replyTurnId ?? null, JSON.stringify(input.used ?? [])],
  );
  return rows[0]!.id;
}

const recoveryInput = (sinceIso: string) => ({ userId: USER, text: request.text, sinceIso, clientTurnId: KEY });
const sendState = async () => (await db.query<{ state: string }>('SELECT state FROM conversation_sends WHERE user_id = $1 AND client_turn_id = $2', [USER, KEY])).rows[0]?.state;

for (const retryEntry of [undefined, SECOND_ENTRY]) {
  test(`brain165: first500 leaves pending person;75s retry uses stored entry when body entryId is ${retryEntry ? 'changed' : 'omitted'}`, () => withDoor(async (h) => {
    await putRecoveryEntry();
    await putRecoveryEntry(SECOND_ENTRY);
    let personId = '';
    h.setAgent({ 'POST /conversation': async () => {
      if (brainCalls(h).length === 1) {
        personId = await recoveryTurn({ role: 'person', at: at(h), rawContentId: ENTRY, clientTurnId: KEY, replyState: 'pending' });
        return { status: 500, body: { error: 'model unavailable after person commit' } };
      }
      const replyId = await recoveryTurn({ role: 'companion', text: 'the recovered real reply', at: at(h), rawContentId: ENTRY });
      await db.query(`UPDATE conversation_turns SET reply_state = 'complete', reply_turn_id = $1 WHERE id = $2`, [replyId, personId]);
      return { status: 200, body: { intent: 'question', reply: 'the recovered real reply', used: [{ kind: 'item', id: ENTRY }], cut: [] } };
    } });
    assert.equal((await send(h, USER, { ...request, entryId: ENTRY })).status, 502);
    assert.equal(await sendState(), 'pending');
    h.clock.now += 30_000;
    assert.equal((await send(h)).status, 504);
    assert.equal(brainCalls(h).length, 1, 'still inside the75s in-flight window');
    h.clock.now += 45_000;
    const retry = await send(h, USER, { ...request, ...(retryEntry ? { entryId: retryEntry } : {}) });
    assert.equal(retry.status, 200);
    assert.deepEqual((retry.body as { data: unknown }).data, { reply: { text: 'the recovered real reply', intent: 'question', used: [{ kind: 'entry', id: ENTRY }] } });
    assert.equal(brainCalls(h).length, 2, 'pending is retried, never finalized as silence');
    assert.deepEqual(brainCalls(h)[1]!.body, { userId: USER, text: request.text, rawContentId: ENTRY, clientTurnId: KEY });
    assert.equal(await sendState(), 'done');
    assert.equal((await db.query(`SELECT 1 FROM conversation_turns WHERE role = 'person' AND client_turn_id = $1`, [KEY])).rows.length, 1);
    assert.deepEqual((await send(h)).body, retry.body, 'the recovered real reply is the replay');
    assert.equal(brainCalls(h).length, 2);
  }));
}

test('brain165: lost completed response uses exact owned pointer despite ties, neighbors, same words and newer pending duplicates', () => withDoor(async (h) => {
  await putRecoveryEntry();
  h.setAgent({ 'POST /conversation': async () => {
    await recoveryTurn({ role: 'person', at: at(h), clientTurnId: SECOND_KEY, replyState: 'complete' });
    await recoveryTurn({ role: 'companion', text: 'the neighboring reply is wrong', at: at(h) });
    const exact = await recoveryTurn({ role: 'companion', text: 'the exact owned reply', at: at(h, -1), used: [{ kind: 'pattern', id: PATTERN }] });
    await recoveryTurn({ role: 'person', at: at(h), clientTurnId: KEY, replyState: 'complete', replyTurnId: exact, rawContentId: ENTRY });
    const other = await recoveryTurn({ userId: OTHER, role: 'companion', text: 'private other-person reply', at: at(h) });
    await recoveryTurn({ userId: OTHER, role: 'person', at: at(h), clientTurnId: KEY, replyState: 'complete', replyTurnId: other });
    // A failed/retried key may have many person rows: apply complete-first ordering BEFORE the bound.
    await db.query(`INSERT INTO conversation_turns (user_id, role, text, created_at, raw_content_id, client_turn_id, reply_state)
      SELECT $1, 'person', $2, $3::timestamptz + interval '1 second', $4, $5, 'pending' FROM generate_series(1, 201)`, [USER, request.text, at(h), ENTRY, KEY]);
    return { status: 500, body: { error: 'response lost after completion commit' } };
  } });
  assert.equal((await send(h, USER, { ...request, entryId: ENTRY })).status, 502);
  h.clock.now += 75_000;
  const retry = await send(h);
  assert.equal(retry.status, 200);
  assert.deepEqual((retry.body as { data: unknown }).data, { reply: { text: 'the exact owned reply', intent: 'chat', used: [{ kind: 'pattern', id: PATTERN }] } });
  assert.equal(brainCalls(h).length, 1, 'completed marker avoids all model retries');
  assert.equal(await sendState(), 'done');
}));

test('brain165: complete marker with a NULL pointer confirms silence without taking a neighboring reply', () => withDoor(async (h) => {
  h.setAgent({ 'POST /conversation': async () => {
    await recoveryTurn({ role: 'person', at: at(h), clientTurnId: KEY, replyState: 'complete' });
    await recoveryTurn({ role: 'companion', text: 'not this send', at: at(h, 1) });
    return { status: 500, body: { error: 'response lost after confirmed silence' } };
  } });
  assert.equal((await send(h)).status, 502);
  h.clock.now += 75_000;
  const retry = await send(h);
  assert.deepEqual(retry.body, fixture('conversation.response.silent.json'));
  assert.equal(brainCalls(h).length, 1);
}));

test('brain165: forgetting a companion sets its complete marker pointer NULL and recovery stays silent', () => withDoor(async (h) => {
  await putRecoveryEntry();
  await putRecoveryEntry(SECOND_ENTRY);
  let marker = '';
  h.setAgent({ 'POST /conversation': async () => {
    const companion = await recoveryTurn({ role: 'companion', text: 'forgotten reply', at: at(h), rawContentId: SECOND_ENTRY });
    marker = await recoveryTurn({ role: 'person', at: at(h), rawContentId: ENTRY, clientTurnId: KEY, replyState: 'complete', replyTurnId: companion });
    return { status: 500, body: { error: 'response lost' } };
  } });
  assert.equal((await send(h, USER, { ...request, entryId: ENTRY })).status, 502);
  // The forget's row deletion exercises the REAL self-FK ON DELETE SET NULL, not a scripted recovery result.
  await db.query('DELETE FROM conversation_turns WHERE user_id = $1 AND raw_content_id = $2', [USER, SECOND_ENTRY]);
  assert.equal((await db.query<{ reply_turn_id: string | null }>('SELECT reply_turn_id FROM conversation_turns WHERE id = $1', [marker])).rows[0]?.reply_turn_id, null);
  await recoveryTurn({ role: 'companion', text: 'neighbor after forget', at: at(h, 1) });
  h.clock.now += 75_000;
  const retry = await send(h);
  assert.deepEqual(retry.body, fixture('conversation.response.silent.json'));
  assert.equal(brainCalls(h).length, 1);
}));

test('brain165: a pending marker with no raw link ends as not_found: never silence, never an unlinked model retry', () => withDoor(async (h) => {
  h.setAgent({ 'POST /conversation': async () => {
    await recoveryTurn({ role: 'person', at: at(h), clientTurnId: KEY, replyState: 'pending' });
    return { status: 500, body: { error: 'pending with lost raw link' } };
  } });
  assert.equal((await send(h)).status, 502);
  h.clock.now += 75_000;
  for (const body of [{ ...request, entryId: SECOND_ENTRY }, request]) {
    const retry = await send(h, USER, body);
    assert.equal(retry.status, 404);
    assert.equal(code(retry.body), 'not_found', 'final for the outbox: no retryAfterSeconds loop');
  }
  // The row is kept: forgetting it would let the next retry of this key reach the brain without the link.
  assert.equal(await sendState(), 'pending');
  assert.equal(brainCalls(h).length, 1);
}));

const HOURS = 3_600_000;
const refusals = async () => (await db.query<{ refusals: number }>('SELECT refusals FROM conversation_sends WHERE user_id = $1 AND client_turn_id = $2', [USER, KEY])).rows[0]?.refusals;

test('brain165: a live-link pending marker first retried hours later still recovers: time alone never ends a send', () => withDoor(async (h) => {
  await putRecoveryEntry();
  let personId = '';
  h.setAgent({ 'POST /conversation': async () => {
    if (brainCalls(h).length === 1) {
      personId = await recoveryTurn({ role: 'person', at: at(h), rawContentId: ENTRY, clientTurnId: KEY, replyState: 'pending' });
      return { status: 500, body: { error: 'model unavailable after person commit' } };
    }
    const replyId = await recoveryTurn({ role: 'companion', text: 'the reply after a long while offline', at: at(h), rawContentId: ENTRY });
    await db.query(`UPDATE conversation_turns SET reply_state = 'complete', reply_turn_id = $1 WHERE id = $2`, [replyId, personId]);
    return { status: 200, body: { intent: 'chat', reply: 'the reply after a long while offline', used: [], cut: [] } };
  } });
  assert.equal((await send(h, USER, { ...request, entryId: ENTRY })).status, 502);
  // The phone was offline or suspended: the outbox's FIRST retry comes 5 hours later, with no entryId.
  h.clock.now += 5 * HOURS;
  const retry = await send(h);
  assert.equal(retry.status, 200, `not ${code(retry.body)}`);
  assert.deepEqual((retry.body as { data: unknown }).data, { reply: { text: 'the reply after a long while offline', intent: 'chat', used: [] } });
  assert.deepEqual(brainCalls(h)[1]!.body, { userId: USER, text: request.text, rawContentId: ENTRY, clientTurnId: KEY });
  assert.equal(await sendState(), 'done');
}));

test('brain165: a pending marker the brain keeps refusing ends at the refusal count: not_found, then no further brain calls', () => withDoor(async (h) => {
  await putRecoveryEntry();
  h.setAgent({ 'POST /conversation': async () => {
    if (brainCalls(h).length === 1) {
      await recoveryTurn({ role: 'person', at: at(h), rawContentId: ENTRY, clientTurnId: KEY, replyState: 'pending' });
      return { status: 500, body: { error: 'after person commit' } };
    }
    return { status: 400, body: { error: 'not their entry' } };
  } });
  assert.equal((await send(h, USER, { ...request, entryId: ENTRY })).status, 502);
  h.clock.now += 5 * HOURS;
  for (let n = 1; n < PENDING_REFUSALS_MAX; n += 1) {
    assert.equal((await send(h)).status, 400, 'a refusal that may not repeat is still retried');
    assert.equal(await refusals(), n);
  }
  const last = await send(h);
  assert.equal(last.status, 404, 'the refusal that reaches the count is final');
  assert.equal(code(last.body), 'not_found');
  assert.equal(brainCalls(h).length, 1 + PENDING_REFUSALS_MAX);
  for (let i = 0; i < 2; i += 1) assert.equal(code((await send(h)).body), 'not_found');
  assert.equal(brainCalls(h).length, 1 + PENDING_REFUSALS_MAX, 'refused out: the brain is not asked again');
  assert.equal(await sendState(), 'pending', 'kept, so a stray retry cannot ask without the link');
}));

test('brain165: 5xx answers and timeouts are not refusals: a pending marker is retried past the count', () => withDoor(async (h) => {
  await putRecoveryEntry();
  h.setAgent({ 'POST /conversation': async () => {
    if (brainCalls(h).length === 1) await recoveryTurn({ role: 'person', at: at(h), rawContentId: ENTRY, clientTurnId: KEY, replyState: 'pending' });
    return { status: 500, body: { error: 'model unavailable' } };
  } });
  assert.equal((await send(h, USER, { ...request, entryId: ENTRY })).status, 502);
  h.clock.now += 75_000;
  for (let i = 0; i < PENDING_REFUSALS_MAX + 2; i += 1) assert.equal((await send(h)).status, 502);
  assert.equal(await refusals(), 0);
  assert.equal(brainCalls(h).length, PENDING_REFUSALS_MAX + 3);
}));

test('brain165: an unreadable marker is internal until the refusal count, then not_found; a completion found late is still the answer', () => withDoor(async (h) => {
  await putRecoveryEntry(SECOND_ENTRY, OTHER);
  let marker = '';
  h.setAgent({ 'POST /conversation': async () => {
    marker = await recoveryTurn({ role: 'person', at: at(h), rawContentId: SECOND_ENTRY, clientTurnId: KEY, replyState: 'pending' });
    return { status: 500, body: { error: 'after person commit' } };
  } });
  assert.equal((await send(h)).status, 502);
  h.clock.now += 5 * HOURS;
  for (let n = 1; n < PENDING_REFUSALS_MAX; n += 1) assert.equal((await send(h)).status, 500, 'fail closed, row kept, whatever the age');
  for (let i = 0; i < 2; i += 1) assert.equal(code((await send(h)).body), 'not_found');
  assert.equal(await refusals(), PENDING_REFUSALS_MAX, 'counted once per unreadable read, not after the count is reached');
  assert.equal(brainCalls(h).length, 1);
  await db.query(`UPDATE conversation_turns SET reply_state = 'complete', raw_content_id = NULL WHERE id = $1`, [marker]);
  assert.deepEqual((await send(h)).body, fixture('conversation.response.silent.json'));
  assert.equal(await sendState(), 'done');
}));

test('brain165: a database error in the recovery lookup is never not_found, however old the send: internal, retryable, not counted', async () => {
  const real = store();
  let down = true;
  const flaky: ConversationStore = { ...real, findLanded: async (input) => { if (down) throw new Error('conversation_turns marker lookup failed (57014)'); return real.findLanded(input); } };
  await withDoor(async (h) => {
    await putRecoveryEntry();
    h.setAgent({ 'POST /conversation': async () => {
      const companion = await recoveryTurn({ role: 'companion', text: 'kept through the blip', at: at(h), rawContentId: ENTRY });
      await recoveryTurn({ role: 'person', at: at(h), rawContentId: ENTRY, clientTurnId: KEY, replyState: 'complete', replyTurnId: companion });
      return { status: 500, body: { error: 'response lost' } };
    } });
    assert.equal((await send(h, USER, { ...request, entryId: ENTRY })).status, 502);
    h.clock.now += 30 * HOURS;
    for (let i = 0; i < PENDING_REFUSALS_MAX + 1; i += 1) {
      const blip = await send(h);
      assert.equal(blip.status, 500);
      assert.equal(code(blip.body), 'internal');
    }
    assert.equal(await refusals(), 0);
    down = false;
    const retry = await send(h);
    assert.deepEqual((retry.body as { data: unknown }).data, { reply: { text: 'kept through the blip', intent: 'chat', used: [] } });
  }, { conversation: flaky });
});

// ── A connection that never opened (PR #408 review) ─────────────────────────

test('(e) no connection and nothing landed: the attempt is forgotten and the retry calls again', () => withDoor(async (h) => {
  h.setAgent({ 'POST /conversation': () => 'drop' });
  const down = await send(h);
  assert.equal(down.status, 502);
  assert.equal(code(down.body), 'upstream_unavailable');
  assert.equal((await db.query('SELECT 1 FROM conversation_sends')).rows.length, 0);
  h.setAgent({ 'POST /conversation': brainReply });
  assert.equal((await send(h)).status, 200);
  assert.equal(brainCalls(h).length, 2);
}));

test('(e) no connection and the landed lookup fails: the network error is the answer and the row stays pending', async () => {
  const real = store();
  const failing: ConversationStore = { ...real, findLanded: async () => { throw new Error('conversation_turns marker lookup failed (57014)'); } };
  await withDoor(async (h) => {
    h.setAgent({ 'POST /conversation': () => 'drop' });
    const down = await send(h);
    assert.equal(down.status, 502);
    assert.equal(code(down.body), 'upstream_unavailable', 'not a generic internal');
    assert.equal(await sendState(), 'pending', 'a failed lookup proves nothing: not forgotten');
    // The swallowed failure is still visible: the door, the person's id and the database code, nothing else.
    const noted = h.logLines.map((l) => JSON.parse(l) as Record<string, unknown>).filter((l) => l.door === LOOKUP_FAILED_LOG);
    assert.deepEqual(noted, [{ door: LOOKUP_FAILED_LOG, userId: USER, status: 500, code: 'internal', ms: 0, dbCode: '57014' }]);
    assert.equal(h.logLines.join('').includes(request.text), false);
  }, { conversation: failing });
});

test('brain165: a pending marker carries its stored raw link rather than masquerading as a completed silent send', () => withDoor(async (h) => {
  await putRecoveryEntry();
  await recoveryTurn({ role: 'person', at: at(h), rawContentId: ENTRY, clientTurnId: KEY, replyState: 'pending' });
  const input = recoveryInput(at(h, -2000));
  assert.deepEqual(await store().findLanded(input), { landed: true, state: 'pending', rawContentId: ENTRY });
}));

test('brain165: marked person rows under another key or owner never count as legacy same-word recovery', () => withDoor(async (h) => {
  await recoveryTurn({ role: 'person', at: at(h), clientTurnId: SECOND_KEY, replyState: 'pending' });
  await recoveryTurn({ role: 'companion', text: 'other-key reply', at: at(h, 1) });
  const other = await recoveryTurn({ userId: OTHER, role: 'companion', text: 'other-owner reply', at: at(h) });
  await recoveryTurn({ userId: OTHER, role: 'person', at: at(h), clientTurnId: KEY, replyState: 'complete', replyTurnId: other });
  const input = recoveryInput(at(h, -2000));
  assert.deepEqual(await store().findLanded(input), { landed: false });
}));

for (const wrongPointer of ['foreign', 'person'] as const) {
  test(`brain165: a complete marker's ${wrongPointer} pointer fails closed instead of returning a reply or invented silence`, () => withDoor(async (h) => {
    const pointed = await recoveryTurn({ userId: wrongPointer === 'foreign' ? OTHER : USER, role: wrongPointer === 'person' ? 'person' : 'companion', at: at(h), text: 'must not be returned' });
    await recoveryTurn({ role: 'person', at: at(h), clientTurnId: KEY, replyState: 'complete', replyTurnId: pointed });
    const input = recoveryInput(at(h, -2000));
    await assert.rejects(store().findLanded(input), /conversation_turns/);
  }));
}

for (const status of [400, 429]) {
  test(`brain165: a known pending marker survives a retry's${status} so the next omitted-entry retry still uses its stored entry`, () => withDoor(async (h) => {
    await putRecoveryEntry();
    let personId = '';
    h.setAgent({ 'POST /conversation': async () => {
      const n = brainCalls(h).length;
      if (n === 1) {
        personId = await recoveryTurn({ role: 'person', at: at(h), rawContentId: ENTRY, clientTurnId: KEY, replyState: 'pending' });
        return { status: 500, body: { error: 'after person commit' } };
      }
      if (n === 2) return { status, body: { error: 'refused before this retry wrote' } };
      const companion = await recoveryTurn({ role: 'companion', text: 'third try real reply', at: at(h), rawContentId: ENTRY });
      await db.query(`UPDATE conversation_turns SET reply_state = 'complete', reply_turn_id = $1 WHERE id = $2`, [companion, personId]);
      return { status: 200, body: { intent: 'chat', reply: 'third try real reply', used: [], cut: [] } };
    } });
    assert.equal((await send(h, USER, { ...request, entryId: ENTRY })).status, 502);
    h.clock.now += 75_000;
    assert.equal((await send(h)).status, status);
    assert.equal(await sendState(), 'pending');
    assert.equal((await send(h)).status, 200);
    assert.deepEqual(brainCalls(h).slice(1).map((c) => c.body), [
      { userId: USER, text: request.text, rawContentId: ENTRY, clientTurnId: KEY },
      { userId: USER, text: request.text, rawContentId: ENTRY, clientTurnId: KEY },
    ]);
  }));
}


test('brain165: a pending person marker cannot redirect recovery to another owner raw entry', () => withDoor(async (h) => {
  await putRecoveryEntry(SECOND_ENTRY, OTHER);
  await recoveryTurn({ role: 'person', at: at(h), rawContentId: SECOND_ENTRY, clientTurnId: KEY, replyState: 'pending' });
  const input = recoveryInput(at(h, -2000));
  await assert.rejects(store().findLanded(input), /conversation_turns/);
}));


for (const forgotten of ['surviving', 'removed', 'uppercase'] as const) {
  test(`brain165: an omitted-entry old-key retry stays deleted with ${forgotten} raw/marker state`, () => withDoor(async (h) => {
    await putRecoveryEntry();
    await db.query(`UPDATE raw_content SET metadata = $1::jsonb WHERE id = $2`, [JSON.stringify({ client_entry_id: forgotten === 'uppercase' ? KEY.toUpperCase() : KEY }), ENTRY]);
    await recoveryTurn({ role: 'person', at: at(h), rawContentId: ENTRY, clientTurnId: KEY, replyState: 'pending' });
    const tombstoned = await asServiceRole(db, async () => (await db.query<{ ok: boolean }>(
      `SELECT entry_tombstone($1, $2, ARRAY['entry'], $3) AS ok`, [USER, ENTRY, at(h)],
    )).rows[0]!.ok);
    assert.equal(tombstoned, true);
    if (forgotten === 'removed') {
      await db.query('DELETE FROM conversation_turns WHERE user_id = $1 AND raw_content_id = $2', [USER, ENTRY]);
      await db.query('DELETE FROM raw_content WHERE user_id = $1 AND id = $2', [USER, ENTRY]);
    }
    h.setAgent({ 'POST /conversation': async () => {
      // The old unlinked path would create a second copy; make that observable in the real DB.
      await putRecoveryEntry(SECOND_ENTRY);
      return brainReply();
    } });
    const retry = await send(h);
    assert.equal(retry.status, 404);
    assert.equal(code(retry.body), 'not_found');
    assert.equal(brainCalls(h).length, 0);
    assert.equal((await db.query('SELECT 1 FROM raw_content WHERE id = $1', [SECOND_ENTRY])).rows.length, 0, 'no unlinked copy');
    assert.equal((await db.query('SELECT 1 FROM conversation_sends')).rows.length, 0, 'no new replay row');
  }));
}

test('brain165: a recorded tombstone wins over an old cached done reply', () => withDoor(async (h) => {
  h.setAgent({ 'POST /conversation': brainReply });
  assert.equal((await send(h)).status, 200);
  // A tombstone from pre044 can coexist with its old done row; do not return the cached forgotten words.
  await db.query('INSERT INTO entry_tombstones (user_id, entry_id, client_entry_id, deleted_at) VALUES ($1, $2, $3, $4)', [USER, ENTRY, KEY, at(h)]);
  const retry = await send(h);
  assert.equal(retry.status, 404);
  assert.equal(code(retry.body), 'not_found');
  assert.equal(brainCalls(h).length, 1);
}));

test('brain165: another owner tombstone with the same client key does not block this person', () => withDoor(async (h) => {
  await putRecoveryEntry(SECOND_ENTRY, OTHER);
  await db.query('INSERT INTO entry_tombstones (user_id, entry_id, client_entry_id, deleted_at) VALUES ($1, $2, $3, $4)', [OTHER, SECOND_ENTRY, KEY, at(h)]);
  h.setAgent({ 'POST /conversation': brainReply });
  assert.equal((await send(h)).status, 200);
  assert.equal(brainCalls(h).length, 1);
  assert.equal(await sendState(), 'done');
}));
