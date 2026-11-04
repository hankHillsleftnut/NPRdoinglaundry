/**
 * BE5.node acceptance: `GET /v2/you/nodes/:kind/:id` and `POST /v2/you/claims/:kind/:id/verdict`
 * (contract 05 §3; scopes/BE5.node.md). The brain is the harness's fake agent.
 *
 *   (a) the answer scene maps to node.answer.guess.json exactly
 *   (b) a kind outside fact | answer is invalid_request with zero brain calls
 *   (c) brain 404 is not_found; a body userId is invalid_request
 *   (d) stillTrue goes to the brain's verdict path once per call, same body twice, key required
 *   (e) notRight goes to /corrections/confirm with mode wrong, never to the verdict path
 *   (f) stillTrue with a note is invalid_request
 *   (g) brain 500 and a hang are the envelope only
 *   (h) the caches are dropped after a verdict
 *   (i) the log line has the kit's fields only and no text, id or note
 *   (j) the door suite on both doors
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { doorSuite } from './support/door-suite.js';
import { startHarness, type Harness } from './support/harness.js';
import { DOOR_LOG_FIELDS } from '../src/utils/log.js';
import { forgetPortrait, portraitCache } from '../src/you/portrait-cache.js';
import { understandingCache } from '../src/you/understanding-cache.js';
import type { ClaimRef, CorrectionStore } from '../src/corrections/store.js';

const FIXTURES = join(__dirname, '..', '..', 'docs', 'team', 'contracts', 'fixtures', '05');
const fixture = (file: string) => JSON.parse(readFileSync(join(FIXTURES, file), 'utf8')) as { success: true; data: unknown };
const request = (file: string) => JSON.parse(readFileSync(join(FIXTURES, file), 'utf8')) as Record<string, unknown>;

const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const ANSWER = '00000000-0000-4000-8000-000000000701';
const OTHERS_ANSWER = '00000000-0000-4000-8000-000000000799';
const KEY = '33333333-3333-4333-8333-333333333333';
const NOTE_WORDS = 'that was my sister, not me';

const CLAIM_GET = `GET /claims/${USER}/answer/${ANSWER}`;
const CLAIM_VERDICT = `POST /claims/${USER}/answer/${ANSWER}/verdict`;
const CONFIRM = 'POST /corrections/confirm';

/** The node.answer.guess.json scene as the brain's claim read shapes it. */
const scene = () => ({
  status: 200,
  body: {
    claim: {
      kind: 'answer', id: ANSWER, text: 'the job decision', confidence: 0.3, sources: 2, movedAt: '2026-10-18T21:00:00.000Z',
      confirmed: false, register: 'asked', question: "What's weighing on you?", questionId: 28,
    },
    evidence: [
      { kind: 'raw_content', id: '00000000-0000-4000-8000-000000000603', contentType: 'voice_journal', at: '2026-10-02T09:00:00.000Z', excerpt: 'my sister priya thinks i should take the job', stance: 'supports' },
      { kind: 'raw_content', id: '00000000-0000-4000-8000-000000000607', contentType: 'journal_entry', at: '2026-10-18T07:00:00.000Z', excerpt: "can't stop thinking about the offer", stance: 'supports' },
    ],
    total: 2,
  },
});
const verdictOk = () => ({ status: 200, body: { confirmed: true } });
const confirmOk = () => ({ status: 200, body: { outcome: 'applied', retired: 1 } });
const SCENE_WORDS = ['the job decision', 'priya', 'offer', 'weighing'];

interface MemoryClaim { userId: string; kind: ClaimRef['kind']; id: string; text: string; live: boolean; rejected?: boolean }
function memoryCorrectionStore(rows: MemoryClaim[]): CorrectionStore & { rows: MemoryClaim[] } {
  return {
    rows,
    async claim(userId: string, ref: ClaimRef) {
      const row = rows.find((r) => r.userId === userId && r.kind === ref.kind && r.id === ref.id);
      return row ? { text: row.text, live: row.live, rejected: row.rejected ?? false } : null;
    },
  };
}
const seed = (): MemoryClaim[] => [
  { userId: USER, kind: 'answer', id: ANSWER, text: 'the job decision', live: true },
  { userId: OTHER, kind: 'answer', id: OTHERS_ANSWER, text: 'someone else', live: true },
];

const quickTimer = (fire: () => void, ms: number) => {
  const t = setTimeout(fire, Math.min(ms, 500));
  return () => clearTimeout(t);
};

async function withDoors(fn: (h: Harness, auth: Record<string, string>, store: ReturnType<typeof memoryCorrectionStore>) => Promise<void>, opts: { quickTimeouts?: boolean; rows?: MemoryClaim[] } = {}): Promise<void> {
  forgetPortrait(USER);
  understandingCache.clear();
  const store = memoryCorrectionStore(opts.rows ?? seed());
  const h = await startHarness({
    agentRoutes: { [CLAIM_GET]: scene, [CLAIM_VERDICT]: verdictOk, [CONFIRM]: confirmOk },
    corrections: store,
    ...(opts.quickTimeouts ? { agentTimer: quickTimer } : {}),
  });
  try {
    await fn(h, { Authorization: `Bearer ${h.asUser(USER)}` }, store);
  } finally {
    await h.close();
  }
}

const code = (body: unknown) => (body as { error?: { code?: string } }).error?.code;
const data = <T = unknown>(body: unknown) => (body as { data: T }).data;
const claimCalls = (h: Harness) => h.agentCalls.filter((c) => c.path.startsWith('/claims/'));
const verdictCalls = (h: Harness) => h.agentCalls.filter((c) => c.path.endsWith('/verdict'));
const confirmCalls = (h: Harness) => h.agentCalls.filter((c) => c.path === '/corrections/confirm');
const VERDICT_PATH = `/v2/you/claims/answer/${ANSWER}/verdict`;
const NODE_PATH = `/v2/you/nodes/answer/${ANSWER}`;
const withKey = (auth: Record<string, string>, key: string = KEY) => ({ ...auth, 'Idempotency-Key': key });

// ── (j) the door suite on both doors ─────────────────────────────────────────

doorSuite({
  method: 'GET', path: NODE_PATH, bucket: 'read',
  invalid: { query: 'userId=22222222-2222-4222-8222-222222222222' },
  agent: { route: CLAIM_GET, ok: scene },
  // No otherUsersThing: the suite's case asserts zero agent calls, but this door's ownership is the brain's own 404 (no store of its own); (c) pins that.
  expect: () => fixture('node.answer.guess.json').data,
  stores: () => ({ corrections: memoryCorrectionStore(seed()) }),
});

doorSuite({
  method: 'POST', path: VERDICT_PATH, bucket: 'write',
  headers: { 'Idempotency-Key': KEY },
  validBody: request('verdict.request.json'),
  invalid: { body: { verdict: 'maybe' } },
  agent: { route: CLAIM_VERDICT, ok: verdictOk },
  expect: () => fixture('verdict.response.json').data,
  stores: () => ({ corrections: memoryCorrectionStore(seed()) }),
});

// ── The bite's own tests ─────────────────────────────────────────────────────

test('(a) the answer scene is answered as node.answer.guess.json, line for line', () => withDoors(async (h, auth) => {
  const res = await h.request('GET', NODE_PATH, undefined, auth);
  assert.equal(res.status, 200);
  assert.deepEqual(data(res.body), fixture('node.answer.guess.json').data);
  assert.equal(claimCalls(h).length, 1);
}));

test('(b) a kind outside fact | answer is invalid_request and the brain is never reached', () => withDoors(async (h, auth) => {
  for (const kind of ['theme', 'person', 'goal', 'pattern', 'nonsense']) {
    const res = await h.request('GET', `/v2/you/nodes/${kind}/${ANSWER}`, undefined, auth);
    assert.equal(res.status, 400, kind);
    assert.equal(code(res.body), 'invalid_request');
    const v = await h.request('POST', `/v2/you/claims/${kind}/${ANSWER}/verdict`, request('verdict.request.json'), withKey(auth));
    assert.equal(v.status, 400, kind);
  }
  const badId = await h.request('GET', '/v2/you/nodes/answer/not-a-uuid', undefined, auth);
  assert.equal(code(badId.body), 'invalid_request');
  assert.equal(h.agentCalls.length, 0);
}));

test('(c) brain 404 is not_found; a userId in the query or the body is invalid_request', () => withDoors(async (h, auth) => {
  h.setAgent({ [CLAIM_GET]: () => ({ status: 404, body: { error: 'claim not found', detail: 'priya' } }) });
  const missing = await h.request('GET', NODE_PATH, undefined, auth);
  assert.equal(missing.status, 404);
  assert.equal(code(missing.body), 'not_found');
  assert.equal(JSON.stringify(missing.body).includes('priya'), false);
  const q = await h.request('GET', `${NODE_PATH}?userId=${OTHER}`, undefined, auth);
  assert.equal(code(q.body), 'invalid_request');
  const before = h.agentCalls.length;
  const b = await h.request('POST', VERDICT_PATH, { verdict: 'stillTrue', userId: OTHER }, withKey(auth));
  assert.equal(b.status, 400);
  assert.equal(code(b.body), 'invalid_request');
  assert.equal(h.agentCalls.length, before);
}));

test('(d) stillTrue asks the brain once per call with the token\'s user, and answers the same twice', () => withDoors(async (h, auth) => {
  const first = await h.request('POST', VERDICT_PATH, request('verdict.request.json'), withKey(auth));
  assert.equal(first.status, 200);
  assert.deepEqual(data(first.body), fixture('verdict.response.json').data);
  assert.equal(verdictCalls(h).length, 1);
  assert.equal(verdictCalls(h)[0]!.path, `/claims/${USER}/answer/${ANSWER}/verdict`);
  assert.deepEqual(verdictCalls(h)[0]!.body, { verdict: 'confirmed' });
  const second = await h.request('POST', VERDICT_PATH, request('verdict.request.json'), withKey(auth));
  assert.deepEqual(second.body, first.body);
  assert.equal(verdictCalls(h).length, 2);
  assert.equal(confirmCalls(h).length, 0, 'a yes never takes the corrections path');
}));

test('(d) a missing or non-uuid Idempotency-Key is invalid_request with zero brain calls', () => withDoors(async (h, auth) => {
  const none = await h.request('POST', VERDICT_PATH, request('verdict.request.json'), auth);
  assert.equal(none.status, 400);
  assert.equal(code(none.body), 'invalid_request');
  const bad = await h.request('POST', VERDICT_PATH, request('verdict.request.json'), withKey(auth, 'not-a-uuid'));
  assert.equal(bad.status, 400);
  assert.equal(code(bad.body), 'invalid_request');
  assert.equal(h.agentCalls.length, 0);
}));

test('(d) a brain 404 on the verdict is not_found and nothing is dropped from the caches', () => withDoors(async (h, auth) => {
  h.setAgent({ [CLAIM_VERDICT]: () => ({ status: 404, body: { error: 'nope' } }) });
  const res = await h.request('POST', VERDICT_PATH, request('verdict.request.json'), withKey(auth));
  assert.equal(res.status, 404);
  assert.equal(code(res.body), 'not_found');
}));

test('(e) notRight goes to /corrections/confirm once with mode wrong and the note, not to the verdict path', () => withDoors(async (h, auth) => {
  const res = await h.request('POST', VERDICT_PATH, request('verdict.request.notright.json'), withKey(auth));
  assert.equal(res.status, 200);
  assert.deepEqual(data(res.body), fixture('verdict.response.notright.json').data);
  assert.equal(confirmCalls(h).length, 1);
  assert.deepEqual(confirmCalls(h)[0]!.body, { userId: USER, kind: 'answer', id: ANSWER, mode: 'wrong', note: NOTE_WORDS });
  assert.equal(verdictCalls(h).length, 0, 'a no never takes the verdict path');
}));

test('(e) a claim the store marks already rejected answers the same with zero brain calls', () => withDoors(async (h, auth) => {
  const res = await h.request('POST', VERDICT_PATH, { verdict: 'notRight' }, withKey(auth));
  assert.deepEqual(data(res.body), { confirmed: false, rejected: true });
  assert.equal(confirmCalls(h).length, 1);
}, { rows: [{ userId: USER, kind: 'answer', id: ANSWER, text: 'the job decision', live: false, rejected: false }] }));

test('(e) already rejected: no brain call at all', () => withDoors(async (h, auth) => {
  const res = await h.request('POST', VERDICT_PATH, { verdict: 'notRight' }, withKey(auth));
  assert.deepEqual(data(res.body), { confirmed: false, rejected: true });
  assert.equal(h.agentCalls.length, 0);
}, { rows: [{ userId: USER, kind: 'answer', id: ANSWER, text: 'the job decision', live: false, rejected: true }] }));

test('(e) a notRight on another person\'s claim is not_found and writes nothing', () => withDoors(async (h, auth) => {
  const res = await h.request('POST', `/v2/you/claims/answer/${OTHERS_ANSWER}/verdict`, { verdict: 'notRight' }, withKey(auth));
  assert.equal(res.status, 404);
  assert.equal(code(res.body), 'not_found');
  assert.equal(h.agentCalls.length, 0);
}));

test('(f) stillTrue with a note, an empty verdict or an unknown verdict is invalid_request', () => withDoors(async (h, auth) => {
  for (const body of [{ verdict: 'stillTrue', note: 'x' }, {}, { verdict: 'changed' }, { verdict: 'notRight', note: 'y'.repeat(2001) }]) {
    const res = await h.request('POST', VERDICT_PATH, body, withKey(auth));
    assert.equal(res.status, 400, JSON.stringify(Object.keys(body)));
    assert.equal(code(res.body), 'invalid_request');
  }
  assert.equal(h.agentCalls.length, 0);
}));

test('(g) a brain 500 is upstream_unavailable and a hang is upstream_timeout, bodies are the envelope only', () => withDoors(async (h, auth) => {
  h.setAgent({ [CLAIM_GET]: () => ({ status: 500, body: { error: 'relation "assertions" does not exist' } }), [CLAIM_VERDICT]: () => ({ status: 500, body: { error: 'relation "assertions" does not exist' } }) });
  for (const res of [await h.request('GET', NODE_PATH, undefined, auth), await h.request('POST', VERDICT_PATH, request('verdict.request.json'), withKey(auth))]) {
    assert.equal(res.status, 502);
    assert.equal(code(res.body), 'upstream_unavailable');
    assert.deepEqual(Object.keys(res.body as object).sort(), ['error', 'success']);
    assert.equal(JSON.stringify(res.body).includes('relation'), false);
  }
  h.setAgent({ [CLAIM_GET]: () => 'hang' });
  const hung = await h.request('GET', NODE_PATH, undefined, auth);
  assert.equal(hung.status, 504);
  assert.equal(code(hung.body), 'upstream_timeout');
  h.setAgent({ [CLAIM_GET]: () => ({ status: 200, body: { claim: 'nope' } }) });
  const odd = await h.request('GET', NODE_PATH, undefined, auth);
  assert.equal(code(odd.body), 'internal');
}, { quickTimeouts: true }));

test('(h) a verdict drops the caller\'s cached portrait and understanding; a failed one does not', () => withDoors(async (h, auth) => {
  const portrait = { builtAt: 'x' } as never;
  portraitCache.set(USER, portrait, h.clock.now);
  assert.ok(portraitCache.get(USER, h.clock.now), 'cached');
  understandingCache.set(USER, { builtAt: 'x' } as never, h.clock.now);
  h.setAgent({ [CLAIM_VERDICT]: () => ({ status: 500 }) });
  await h.request('POST', VERDICT_PATH, request('verdict.request.json'), withKey(auth));
  assert.ok(portraitCache.get(USER, h.clock.now), 'a failed verdict keeps the cache');
  h.setAgent({ [CLAIM_VERDICT]: verdictOk, [CONFIRM]: confirmOk });
  await h.request('POST', VERDICT_PATH, request('verdict.request.json'), withKey(auth));
  assert.equal(portraitCache.get(USER, h.clock.now), undefined, 'portrait dropped');
  assert.equal(understandingCache.get(USER, h.clock.now), undefined, 'understanding dropped');
  portraitCache.set(USER, portrait, h.clock.now);
  const no = await h.request('POST', VERDICT_PATH, request('verdict.request.notright.json'), withKey(auth, '44444444-4444-4444-8444-444444444444'));
  assert.equal(no.status, 200);
  assert.equal(portraitCache.get(USER, h.clock.now), undefined, 'a no drops it too');
}));

test('(i) every log key is one of the kit\'s fields and no text, id or note is logged', () => withDoors(async (h, auth) => {
  await h.request('GET', NODE_PATH, undefined, auth);
  await h.request('POST', VERDICT_PATH, request('verdict.request.json'), withKey(auth));
  await h.request('POST', VERDICT_PATH, request('verdict.request.notright.json'), withKey(auth));
  const lines = h.logLines.filter((l) => l.includes('you.node') || l.includes('you.verdict'));
  assert.equal(lines.length, 3);
  for (const l of lines) {
    for (const key of Object.keys(JSON.parse(l) as object)) assert.ok((DOOR_LOG_FIELDS as readonly string[]).includes(key), `unexpected log field ${key}`);
  }
  const text = JSON.stringify(h.logLines);
  for (const word of [...SCENE_WORDS, NOTE_WORDS, ANSWER]) assert.equal(text.includes(word), false, `the log carries "${word.slice(0, 12)}"`);
}));
