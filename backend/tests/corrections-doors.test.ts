/**
 * BE1.7: the "not right" doors, `POST /v2/corrections` and `POST /v2/corrections/confirm`
 * (contract 02 §6), with the door suite on each and the bite's own tests:
 *   (a) each brain outcome maps to its contract fixture body exactly;
 *   (b) cross-person: another person's claim is `not_found` with zero brain calls,
 *       a body `userId` is refused, and the brain only ever receives the token's user;
 *   (c) no double application: the same claim confirmed twice is `applied` twice,
 *       the second with `retired: 0`, and the brain was asked once;
 *   (g) no dropped rejection: `wrong` on a claim that is retired but not rejected
 *       (an earlier `changed`, or superseded by the brain) reaches the brain once;
 *   (d) `about` present → `confirm` with exactly that claim, no brain call, no spend;
 *   (e) the brain's spend 429, timeout and 500 are the envelope's codes, nothing applied;
 *   (f) the suite's "another user's id is a 404" case runs on both doors;
 *   plus one PGlite test proving the store's reads are owner-scoped in SQL.
 * The door tests use a memory store; the brain is the harness's scripted agent.
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { doorSuite } from './support/door-suite.js';
import { startHarness, type Harness } from './support/harness.js';
import { freshDatabase } from './support/database.js';
import { createAgentClaimTables } from './support/agent-tables.js';
import { pgliteQuery } from './support/pglite-query.js';
import { supabaseCorrectionStore, type ClaimRef, type CorrectionStore } from '../src/corrections/store.js';
import { echoFor } from '../src/corrections/doors.js';

const FIXTURES = join(__dirname, '..', '..', 'docs', 'team', 'contracts', 'fixtures', '02');
const fixture = (name: string) => JSON.parse(readFileSync(join(FIXTURES, name), 'utf8')) as { data: unknown };
const request = (name: string) => JSON.parse(readFileSync(join(FIXTURES, name), 'utf8')) as Record<string, unknown>;

const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
/** The fixtures' claims: the fact every correction fixture names, and the answer the confirm fixture lists first. */
const FACT = '00000000-0000-4000-8000-000000000305';
const ANSWER = '00000000-0000-4000-8000-000000000306';
const FACT_TEXT = "you're training for a half marathon";
const ANSWER_TEXT = 'you run to clear your head';
const OTHERS_FACT = '00000000-0000-4000-8000-000000000399';

/** A claim table in memory: what the shared tables hold, keyed by owner, kind and id. */
interface MemoryClaim { userId: string; kind: ClaimRef['kind']; id: string; text: string; live: boolean; rejected?: boolean }
function memoryCorrectionStore(rows: MemoryClaim[]): CorrectionStore & { rows: MemoryClaim[]; reads: number } {
  const store = {
    rows,
    reads: 0,
    async claim(userId: string, ref: ClaimRef) {
      store.reads++;
      const row = rows.find((r) => r.userId === userId && r.kind === ref.kind && r.id === ref.id);
      return row ? { text: row.text, live: row.live, rejected: row.rejected ?? false } : null;
    },
  };
  return store;
}
const seed = (): MemoryClaim[] => [
  { userId: USER, kind: 'fact', id: FACT, text: FACT_TEXT, live: true },
  { userId: USER, kind: 'answer', id: ANSWER, text: ANSWER_TEXT, live: true },
  { userId: OTHER, kind: 'fact', id: OTHERS_FACT, text: 'you take the train to work', live: true },
];

/** The brain's reply to `POST /corrections` for the applied fixture: its echo is capitalised, the door lowers it. */
const brainApplied = () => ({
  status: 200,
  body: {
    outcome: 'applied',
    target: { n: 2, kind: 'fact', id: FACT, text: FACT_TEXT },
    retired: 3,
    echo: 'Got it. I\'ll stop saying "training for the half marathon", and 2 things built on it.',
  },
});
const brainConfirmed = () => ({ status: 200, body: { outcome: 'applied', retired: 3 } });

// ── (f) The door suite on both doors ─────────────────────────────────────────

doorSuite({
  method: 'POST', path: '/v2/corrections', bucket: 'expensive',
  validBody: request('correction.request.minimal.json'),
  invalid: { body: { text: '' } },
  // The thing named is in the body, not the path: the suite sends that body under the first user's token.
  otherUsersThing: () => ({ path: '/v2/corrections', body: { text: 'that is not right', about: { kind: 'fact', id: OTHERS_FACT } } }),
  agent: { route: 'POST /corrections', ok: brainApplied },
  expect: () => fixture('correction.applied.json').data,
  stores: () => ({ corrections: memoryCorrectionStore(seed()) }),
});

doorSuite({
  method: 'POST', path: '/v2/corrections/confirm', bucket: 'write',
  validBody: request('correction.confirm.request.json'),
  invalid: { body: { kind: 'fact', id: FACT, mode: 'maybe' } },
  otherUsersThing: () => ({ path: '/v2/corrections/confirm', body: { kind: 'fact', id: OTHERS_FACT, mode: 'wrong' } }),
  agent: { route: 'POST /corrections/confirm', ok: brainConfirmed },
  expect: () => fixture('correction.confirm.response.json').data,
  stores: () => ({ corrections: memoryCorrectionStore(seed()) }),
});

// ── The bite's own tests ─────────────────────────────────────────────────────

const code = (body: unknown) => (body as { error?: { code?: string } }).error?.code;
const data = <T = unknown>(body: unknown) => (body as { data: T }).data;
/**
 * Every agent timeout fires within half a second: the doors' 30 s and 15 s never pass in a test.
 * Used only by the test that needs a timeout; a loaded machine must not turn a fake agent's reply into one elsewhere.
 */
const quickTimer = (fire: () => void, ms: number) => {
  const t = setTimeout(fire, Math.min(ms, 500));
  return () => clearTimeout(t);
};

async function withDoors(fn: (h: Harness, auth: Record<string, string>, store: ReturnType<typeof memoryCorrectionStore>) => Promise<void>, opts: { quickTimeouts?: boolean } = {}): Promise<void> {
  const store = memoryCorrectionStore(seed());
  const h = await startHarness({ corrections: store, ...(opts.quickTimeouts ? { agentTimer: quickTimer } : {}) });
  try {
    await fn(h, { Authorization: `Bearer ${h.asUser(USER)}` }, store);
  } finally {
    await h.close();
  }
}

test('(a) each brain outcome maps to its contract fixture body exactly', () => withDoors(async (h, auth) => {
  const body = request('correction.request.minimal.json');
  const cases: Array<[string, unknown, string]> = [
    ['not_a_correction', { outcome: 'not_a_correction' }, 'correction.not.json'],
    ['applied', brainApplied().body, 'correction.applied.json'],
    ['confirm', {
      outcome: 'confirm',
      candidates: [
        { n: 3, kind: 'answer', id: ANSWER, text: ANSWER_TEXT },
        { n: 1, kind: 'fact', id: FACT, text: FACT_TEXT },
      ],
    }, 'correction.confirm.json'],
    ['ask_own_words', {
      outcome: 'ask_own_words',
      target: { n: 1, kind: 'fact', id: FACT, text: FACT_TEXT },
      quote: 'i am going to run the half in march',
      writtenOn: '2026-09-02',
    }, 'correction.ask.json'],
  ];
  for (const [label, reply, file] of cases) {
    h.setAgent({ 'POST /corrections': () => ({ status: 200, body: reply }) });
    const res = await h.request('POST', '/v2/corrections', body, auth);
    assert.equal(res.status, 200, label);
    assert.deepEqual(res.body, { success: true, data: fixture(file).data }, label);
  }
  // More than three candidates: the brain's order is kept, the fourth is dropped.
  h.setAgent({ 'POST /corrections': () => ({ status: 200, body: { outcome: 'confirm', candidates: [1, 2, 3, 4].map((n) => ({ n, kind: 'fact', id: FACT, text: `claim ${n}` })) } }) });
  const many = data<{ candidates: Array<{ text: string }> }>((await h.request('POST', '/v2/corrections', body, auth)).body);
  assert.deepEqual(many.candidates.map((c) => c.text), ['claim 1', 'claim 2', 'claim 3']);
  // The confirm door's happy path, with the door-built target and echo over the brain's bare reply.
  h.setAgent({ 'POST /corrections/confirm': brainConfirmed });
  const confirmed = await h.request('POST', '/v2/corrections/confirm', request('correction.confirm.request.json'), auth);
  assert.equal(confirmed.status, 200);
  assert.deepEqual(confirmed.body, { success: true, data: fixture('correction.confirm.response.json').data });
}));

test('(b) another person\'s claim is not_found before the brain, on both doors, and the brain only ever gets the token\'s user', () => withDoors(async (h, auth) => {
  h.setAgent({
    'POST /corrections': brainApplied,
    'POST /corrections/confirm': brainConfirmed,
  });
  const confirm = await h.request('POST', '/v2/corrections/confirm', { kind: 'fact', id: OTHERS_FACT, mode: 'wrong' }, auth);
  assert.equal(confirm.status, 404);
  assert.equal(code(confirm.body), 'not_found');
  const about = await h.request('POST', '/v2/corrections', { text: 'that is not right', about: { kind: 'fact', id: OTHERS_FACT } }, auth);
  assert.equal(about.status, 404);
  assert.equal(code(about.body), 'not_found');
  // A claim of the right kind that does not exist at all, and the person's own claim under the wrong kind: the same answer.
  assert.equal((await h.request('POST', '/v2/corrections/confirm', { kind: 'fact', id: '00000000-0000-4000-8000-000000000000', mode: 'wrong' }, auth)).status, 404);
  assert.equal((await h.request('POST', '/v2/corrections/confirm', { kind: 'answer', id: FACT, mode: 'wrong' }, auth)).status, 404);
  assert.equal(h.agentCalls.length, 0, 'the brain was never asked about a claim that is not theirs');

  // A body userId is refused by the strict schema, on both doors.
  for (const [path, body] of [
    ['/v2/corrections', { text: 'i stopped running', userId: OTHER }],
    ['/v2/corrections/confirm', { kind: 'fact', id: FACT, mode: 'wrong', userId: OTHER }],
  ] as const) {
    const res = await h.request('POST', path, body, auth);
    assert.equal(res.status, 400, path);
    assert.equal(code(res.body), 'invalid_request', path);
  }
  assert.equal(h.agentCalls.length, 0);

  // The brain receives the signed-in person, never anything from the body.
  assert.equal((await h.request('POST', '/v2/corrections', { text: 'i stopped running in september' }, auth)).status, 200);
  assert.equal((await h.request('POST', '/v2/corrections/confirm', { kind: 'fact', id: FACT, mode: 'changed', note: 'stopped in september' }, auth)).status, 200);
  assert.equal(h.agentCalls.length, 2);
  assert.deepEqual(h.agentCalls[0], { method: 'POST', path: '/corrections', body: { userId: USER, text: 'i stopped running in september' } });
  assert.deepEqual(h.agentCalls[1], { method: 'POST', path: '/corrections/confirm', body: { userId: USER, kind: 'fact', id: FACT, mode: 'changed', note: 'stopped in september' } });
}));

test('(c) confirming the same claim twice applies once: both 200, the second retired 0, the brain asked once', () => withDoors(async (h, auth, store) => {
  let applied = 0;
  h.setAgent({
    'POST /corrections/confirm': () => {
      applied++;
      // What the brain does for `wrong`: the claim is retired in the shared tables and its rejection recorded.
      const row = store.rows.find((r) => r.id === FACT)!;
      row.live = false;
      row.rejected = true;
      return { status: 200, body: { outcome: 'applied', retired: 3 } };
    },
  });
  const body = { kind: 'fact', id: FACT, mode: 'wrong', note: 'never did' };
  const first = await h.request('POST', '/v2/corrections/confirm', body, { ...auth, 'Idempotency-Key': 'outbox-1' });
  assert.equal(first.status, 200);
  assert.deepEqual(data(first.body), { outcome: 'applied', retired: 3, target: { kind: 'fact', id: FACT, text: FACT_TEXT }, echo: echoFor(FACT_TEXT, 3) });
  // The response was lost; the app retries with the same words, then the other device sends the other mode.
  const again = await h.request('POST', '/v2/corrections/confirm', body, { ...auth, 'Idempotency-Key': 'outbox-1' });
  assert.equal(again.status, 200);
  assert.deepEqual(data(again.body), { outcome: 'applied', retired: 0, target: { kind: 'fact', id: FACT, text: FACT_TEXT }, echo: echoFor(FACT_TEXT, 0) });
  const other = await h.request('POST', '/v2/corrections/confirm', { kind: 'fact', id: FACT, mode: 'changed' }, auth);
  assert.equal(other.status, 200);
  assert.equal(data<{ retired: number }>(other.body).retired, 0);
  assert.equal(applied, 1, 'the brain applied it once');
  assert.equal(h.agentCalls.length, 1);
}));

test('(g) `wrong` on a claim retired but not rejected reaches the brain once, so the rejection is recorded', () => withDoors(async (h, auth, store) => {
  const row = store.rows.find((r) => r.id === FACT)!;
  h.setAgent({
    'POST /corrections/confirm': (body) => {
      row.live = false;
      if ((body as { mode: string }).mode === 'wrong') row.rejected = true;
      // The brain counts the claim itself, live or not, plus what rested on it.
      return { status: 200, body: { outcome: 'applied', retired: 1 } };
    },
  });
  // "changed" first: retired, not rejected.
  assert.equal((await h.request('POST', '/v2/corrections/confirm', { kind: 'fact', id: FACT, mode: 'changed' }, auth)).status, 200);
  assert.equal(h.agentCalls.length, 1);
  // Then "wrong", with the person's words: the brain must hear it (no rejection is recorded yet), and the words go with it.
  const wrong = await h.request('POST', '/v2/corrections/confirm', { kind: 'fact', id: FACT, mode: 'wrong', note: '  never did  ' }, auth);
  assert.equal(wrong.status, 200);
  assert.deepEqual(data(wrong.body), { outcome: 'applied', retired: 1, target: { kind: 'fact', id: FACT, text: FACT_TEXT }, echo: echoFor(FACT_TEXT, 1) });
  assert.equal(h.agentCalls.length, 2, 'the rejection reached the brain');
  assert.deepEqual(h.agentCalls[1]!.body, { userId: USER, kind: 'fact', id: FACT, mode: 'wrong', note: 'never did' }, 'the note is trimmed');
  // A second "wrong" is now a repeat: recorded already, the brain is not asked again.
  const again = await h.request('POST', '/v2/corrections/confirm', { kind: 'fact', id: FACT, mode: 'wrong' }, auth);
  assert.deepEqual(data(again.body), { outcome: 'applied', retired: 0, target: { kind: 'fact', id: FACT, text: FACT_TEXT }, echo: echoFor(FACT_TEXT, 0) });
  assert.equal(h.agentCalls.length, 2);

  // A fact the brain itself superseded (never corrected by the person) takes a `wrong` the same way.
  const answer = store.rows.find((r) => r.id === ANSWER)!;
  answer.live = false;
  const superseded = await h.request('POST', '/v2/corrections/confirm', { kind: 'answer', id: ANSWER, mode: 'wrong', note: '   ' }, auth);
  assert.equal(superseded.status, 200);
  assert.equal(data<{ retired: number }>(superseded.body).retired, 1);
  assert.equal(h.agentCalls.length, 3);
  assert.deepEqual(h.agentCalls[2]!.body, { userId: USER, kind: 'answer', id: ANSWER, mode: 'wrong' }, 'a blank note is no note');
  // "changed" on it is a true repeat: it is already gone.
  assert.equal(data<{ retired: number }>((await h.request('POST', '/v2/corrections/confirm', { kind: 'answer', id: ANSWER, mode: 'changed' }, auth)).body).retired, 0);
  assert.equal(h.agentCalls.length, 3);
}));

test('the brain\'s applied reply is checked on both doors: a count that is not a whole number is internal, never forwarded', () => withDoors(async (h, auth) => {
  h.setAgent({
    'POST /corrections': () => ({ status: 200, body: { ...brainApplied().body, retired: '3' } }),
    'POST /corrections/confirm': () => ({ status: 200, body: { outcome: 'applied', retired: '3' } }),
  });
  for (const [path, body] of [
    ['/v2/corrections', request('correction.request.minimal.json')],
    ['/v2/corrections/confirm', request('correction.confirm.request.json')],
  ] as const) {
    const res = await h.request('POST', path, body, auth);
    assert.equal(res.status, 500, path);
    assert.equal(code(res.body), 'internal', path);
    assert.equal(JSON.stringify(res.body).includes('applied'), false, path);
  }
}));

test('(d) with `about`, the door answers confirm with exactly that claim: no model call, no spend', () => withDoors(async (h, auth, store) => {
  h.setAgent({ 'POST /corrections': () => { throw new Error('must not be called'); } });
  const res = await h.request('POST', '/v2/corrections', request('correction.request.json'), auth);
  assert.equal(res.status, 200);
  assert.deepEqual(res.body, { success: true, data: { outcome: 'confirm', candidates: [{ kind: 'fact', id: FACT, text: FACT_TEXT }] } });
  assert.equal(h.agentCalls.length, 0, 'the brain\'s model route is never called when the person tapped a claim');
  assert.equal(h.limiter.spentToday(USER, h.clock.now), 0, 'nothing was spent');
  const line = JSON.parse(h.logLines[h.logLines.length - 1]!) as Record<string, unknown>;
  assert.equal(line.door, 'corrections.create');
  assert.equal(line.costUsd, undefined);
  // The pattern kind is a claim too (contract 05 §114).
  store.rows.push({ userId: USER, kind: 'pattern', id: '00000000-0000-4000-8000-000000000301', text: 'under seven hours, four nights running', live: true });
  const pattern = await h.request('POST', '/v2/corrections', { text: 'i sleep fine', about: { kind: 'pattern', id: '00000000-0000-4000-8000-000000000301' } }, auth);
  assert.deepEqual(data(pattern.body), { outcome: 'confirm', candidates: [{ kind: 'pattern', id: '00000000-0000-4000-8000-000000000301', text: 'under seven hours, four nights running' }] });
  // A claim the brain already retired is not offered for a second correction.
  store.rows.find((r) => r.id === FACT)!.live = false;
  const gone = await h.request('POST', '/v2/corrections', request('correction.request.json'), auth);
  assert.equal(gone.status, 404);
  assert.equal(code(gone.body), 'not_found');
  assert.equal(h.agentCalls.length, 0);
}));

test('(e) the brain\'s spend refusal, timeout and failure are the envelope\'s codes, and nothing is reported as applied', () => withDoors(async (h, auth) => {
  const body = request('correction.request.minimal.json');
  h.setAgent({ 'POST /corrections': () => ({ status: 429, body: { error: 'spend limit', spentUsd: 15.2, capUsd: 15 } }) });
  const spend = await h.request('POST', '/v2/corrections', body, auth);
  assert.equal(spend.status, 429);
  assert.equal(code(spend.body), 'spend_limited');
  assert.ok(((spend.body as { error: { retryAfterSeconds?: number } }).error.retryAfterSeconds ?? 0) > 0);
  assert.equal(h.limiter.spentToday(USER, h.clock.now), 0, 'a refusal charges nothing');

  h.setAgent({ 'POST /corrections': () => 'hang' });
  const slow = await h.request('POST', '/v2/corrections', body, auth);
  assert.equal(slow.status, 504);
  assert.equal(code(slow.body), 'upstream_timeout');

  h.setAgent({ 'POST /corrections': () => ({ status: 500, body: { error: 'relation "claim_edges" does not exist' } }) });
  const down = await h.request('POST', '/v2/corrections', body, auth);
  assert.equal(down.status, 502);
  assert.equal(code(down.body), 'upstream_unavailable');

  h.setAgent({ 'POST /corrections/confirm': () => ({ status: 500, body: { error: 'applyCorrection: 42501' } }) });
  const half = await h.request('POST', '/v2/corrections/confirm', request('correction.confirm.request.json'), auth);
  assert.equal(half.status, 502);
  assert.equal(code(half.body), 'upstream_unavailable');

  for (const res of [spend, slow, down, half]) {
    const text = JSON.stringify(res.body);
    assert.equal(text.includes('applied'), false, 'nothing is reported as applied');
    assert.deepEqual(Object.keys(res.body as object).sort(), ['error', 'success'], 'the envelope only');
    assert.equal(/relation|42501|spend limit/.test(text), false, 'the brain\'s words never reach the app');
  }
}, { quickTimeouts: true }));

test('the request schema: text is trimmed and bounded, `about` is a known kind with a uuid, nothing else passes', () => withDoors(async (h, auth) => {
  h.setAgent({ 'POST /corrections': () => ({ status: 200, body: { outcome: 'not_a_correction' } }) });
  for (const body of [
    { text: '   ' },
    { text: 'x'.repeat(2001) },
    { text: 'ok', about: { kind: 'why', id: FACT } },
    { text: 'ok', about: { kind: 'fact', id: 'not-a-uuid' } },
    { text: 'ok', about: { kind: 'fact', id: FACT, text: 'smuggled' } },
    { text: 'ok', extra: true },
  ]) {
    const res = await h.request('POST', '/v2/corrections', body, auth);
    assert.equal(res.status, 400, JSON.stringify(body).slice(0, 60));
  }
  for (const body of [
    { kind: 'fact', id: FACT },
    { kind: 'fact', id: FACT, mode: 'wrong', note: 'x'.repeat(2001) },
    { kind: 'entry', id: FACT, mode: 'wrong' },
  ]) {
    assert.equal((await h.request('POST', '/v2/corrections/confirm', body, auth)).status, 400, JSON.stringify(body).slice(0, 60));
  }
  assert.equal(h.agentCalls.length, 0);
  // Trimmed before the length check and before the brain sees it.
  assert.equal((await h.request('POST', '/v2/corrections', { text: `  ${'y'.repeat(2000)}  ` }, auth)).status, 200);
  assert.equal((h.agentCalls[0]!.body as { text: string }).text.length, 2000);
}));

test('the echo rule: lower-case, the text cut at 120, the count of things built on it only past one', () => {
  assert.equal(echoFor('you take the train', 1), 'got it. i\'ll stop saying "you take the train".');
  assert.equal(echoFor('you take the train', 0), 'got it. i\'ll stop saying "you take the train".');
  assert.equal(echoFor('you take the train', 2), 'got it. i\'ll stop saying "you take the train", and 1 thing built on it.');
  assert.equal(echoFor('you take the train', 3), 'got it. i\'ll stop saying "you take the train", and 2 things built on it.');
  assert.equal(echoFor('a'.repeat(200), 1), `got it. i'll stop saying "${'a'.repeat(120)}".`);
  // The cut never splits a surrogate pair: 119 letters then an emoji keeps the whole emoji, and the JSON stays well formed.
  const emoji = echoFor(`${'a'.repeat(119)}\u{1F3C3}zzz`, 1);
  assert.equal(emoji, `got it. i'll stop saying "${'a'.repeat(119)}\u{1F3C3}".`);
  assert.equal(/[\ud800-\udbff](?![\udc00-\udfff])|(?<![\ud800-\udbff])[\udc00-\udfff]/u.test(emoji), false, 'no lone surrogate');
});

// ── The store over a real Postgres: owner-scoped reads from the brain's tables ──

test('the store reads each kind from the brain\'s table, scoped to the owner, retired rows included', async () => {
  const db = await freshDatabase();
  await createAgentClaimTables(db);
  const store = supabaseCorrectionStore(pgliteQuery(db));
  for (const id of [USER, OTHER]) await db.query(`INSERT INTO users (id, apple_user_id) VALUES ($1, $2)`, [id, `apple-${id}`]);
  await db.query(`INSERT INTO assertions (id, user_id, object_value, status) VALUES ($1, $2, $3, 'active')`, [FACT, USER, JSON.stringify({ raw: 'Training for a half marathon', normalized: 'half marathon' })]);
  await db.query(`INSERT INTO assertions (id, user_id, object_value, status) VALUES ($1, $2, $3, 'retired')`, [OTHERS_FACT, OTHER, JSON.stringify({ normalized: 'the train' })]);
  await db.query(`INSERT INTO question_answers (id, user_id, answer, status) VALUES ($1, $2, $3, 'active')`, [ANSWER, USER, ANSWER_TEXT]);
  const PATTERN = '00000000-0000-4000-8000-000000000301';
  await db.query(`INSERT INTO behavior_patterns (id, user_id, label, status) VALUES ($1, $2, $3, 'user_rejected')`, [PATTERN, USER, 'under seven hours']);
  // The other person rejected their fact (what apply_correction writes for `wrong`); a `changed` fact of this person's has no such row.
  const CHANGED_FACT = '00000000-0000-4000-8000-000000000307';
  await db.query(`INSERT INTO assertions (id, user_id, object_value, status) VALUES ($1, $2, $3, 'retired')`, [CHANGED_FACT, USER, JSON.stringify({ raw: 'you run before work' })]);
  await db.query(`INSERT INTO claim_rejections (user_id, claim_kind, claim_key, source_id) VALUES ($1, 'fact', 'commutes_by|the train', $2)`, [OTHER, OTHERS_FACT]);
  const REJECTED_ANSWER = '00000000-0000-4000-8000-000000000308';
  await db.query(`INSERT INTO question_answers (id, user_id, answer, status, user_verdict) VALUES ($1, $2, $3, 'retired', 'rejected')`, [REJECTED_ANSWER, USER, 'you run at night']);

  assert.deepEqual(await store.claim(USER, { kind: 'fact', id: FACT }), { text: 'Training for a half marathon', live: true, rejected: false });
  assert.deepEqual(await store.claim(USER, { kind: 'answer', id: ANSWER }), { text: ANSWER_TEXT, live: true, rejected: false });
  assert.deepEqual(await store.claim(USER, { kind: 'pattern', id: PATTERN }), { text: 'under seven hours', live: false, rejected: true }, 'a rejected pattern is found, not live, rejected');
  assert.deepEqual(await store.claim(OTHER, { kind: 'fact', id: OTHERS_FACT }), { text: 'the train', live: false, rejected: true }, 'raw missing: the normalized value; retired with a rejection row');
  assert.deepEqual(await store.claim(USER, { kind: 'fact', id: CHANGED_FACT }), { text: 'you run before work', live: false, rejected: false }, 'retired by `changed`: no rejection row, so a `wrong` still has something to record');
  assert.deepEqual(await store.claim(USER, { kind: 'answer', id: REJECTED_ANSWER }), { text: 'you run at night', live: false, rejected: true }, 'an answer the person rejected');
  // The rejection read is owner-scoped too: this person's view of a fact never sees another person's rejection row.
  assert.equal(await store.claim(USER, { kind: 'fact', id: OTHERS_FACT }), null);
  // The other person's claim, by its real id, is null: the SQL carries the owner.
  assert.equal(await store.claim(USER, { kind: 'fact', id: OTHERS_FACT }), null);
  assert.equal(await store.claim(OTHER, { kind: 'fact', id: FACT }), null);
  assert.equal(await store.claim(OTHER, { kind: 'answer', id: ANSWER }), null);
  assert.equal(await store.claim(OTHER, { kind: 'pattern', id: PATTERN }), null);
  // The right id under the wrong kind is null: one table per kind, no cross-table guessing.
  assert.equal(await store.claim(USER, { kind: 'answer', id: FACT }), null);
  await db.close();
});
