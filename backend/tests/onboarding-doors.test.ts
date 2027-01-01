/**
 * BE2.2b.min: first run's answers and complete, against a real Postgres
 * (PGlite: the backend's migrations plus the brain's raw_content columns the
 * door writes). The door suite runs on both doors; the rest proves the rules
 * that keep a person's words theirs: stored once, composed only from their own
 * rows, never read on their own, never in a log line.
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test, { before } from 'node:test';
import { asServiceRole, freshDatabase, insertUser, type PGlite } from './support/database.js';
import { createAgentRawContentColumns, pgliteOnboarding } from './support/pglite-onboarding.js';
import { doorSuite } from './support/door-suite.js';
import { startHarness, type Harness } from './support/harness.js';
import { userLookupWith, type UserRowsClient } from '../src/middleware/auth.js';
import { supabaseOnboardingStore, type OnboardingStore } from '../src/onboarding/store.js';
import { PROFILE_BUDGET_UNITS, QUESTION_KEYS, QUESTION_LINES, answerFingerprint, composeProfile, profileKey } from '../src/onboarding/profile.js';
import { requestHash } from '../src/services/content-insert.js';
import { deriveDedupKey } from '../src/services/dedup-key.js';

const FIXTURES = join(__dirname, '..', '..', 'docs', 'team', 'contracts', 'fixtures', '01');
const fixture = (name: string) => (JSON.parse(readFileSync(join(FIXTURES, name), 'utf8')) as { data: unknown }).data;
const request = JSON.parse(readFileSync(join(FIXTURES, 'answer.create.request.json'), 'utf8')) as {
  questionKey: string; text: string; given: string; clientEntryId: string; createdAt: string;
};
/** The door suite's two people (support/door-suite.ts). */
const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
/** 21 Oct, 23:00Z: the fixtures' day. */
const T0 = Date.parse('2026-10-21T23:00:00.000Z');

let db: PGlite;
let onboarding: OnboardingStore;
function asService<T extends object>(store: T): T {
  return Object.fromEntries(Object.entries(store).map(([k, fn]) => [k, (...a: unknown[]) => asServiceRole(db, () => (fn as (...x: unknown[]) => Promise<unknown>)(...a))])) as T;
}
before(async () => {
  db = await freshDatabase();
  await createAgentRawContentColumns(db);
  onboarding = asService(supabaseOnboardingStore(pgliteOnboarding(db)));
  for (const id of [USER, OTHER]) await db.query(`INSERT INTO users (id, apple_user_id, access) VALUES ($1, $2, 'member')`, [id, `apple-${id}`]);
});

/** The fixture's answer, as the first send stored it (the suite's sends are its replays). */
async function storeFixtureAnswer(): Promise<void> {
  const stored = (fixture('answer.create.response.json') as { answer: { id: string; text: string; createdAt: string; questionKey: string; given: string } }).answer;
  const fp = answerFingerprint(stored);
  const key = deriveDedupKey({ userId: USER, contentType: 'onboarding_answer', content: fp, idempotencyKey: request.clientEntryId }).key;
  await db.query(
    `INSERT INTO raw_content (id, user_id, content_type, content, content_date, metadata, processing_status, authorship, dedup_key, dedup_strategy)
     VALUES ($1, $2, 'onboarding_answer', $3, $4, $5, 'completed', 'self', $6, 'explicit_key') ON CONFLICT DO NOTHING`,
    [stored.id, USER, stored.text, stored.createdAt, JSON.stringify({ questionKey: stored.questionKey, given: stored.given, request_hash: requestHash('onboarding_answer', fp) }), key],
  );
}
const suiteIngested: string[] = [];
const stores = () => ({ onboarding, startIngest: (_u: string, id: string) => { suiteIngested.push(id); } });

doorSuite({
  method: 'POST', path: '/v2/onboarding/answers', bucket: 'write',
  validBody: request,
  invalid: { body: { ...request, questionKey: 'unknown' } },
  headers: { 'Idempotency-Key': request.clientEntryId },
  setup: () => storeFixtureAnswer(),
  expect: () => fixture('answer.create.response.json'),
  stores, now: T0,
});

doorSuite({
  method: 'POST', path: '/v2/onboarding/complete', bucket: 'write',
  validBody: {},
  invalid: { body: { userId: OTHER } },
  expect: () => fixture('onboarding.complete.response.json'),
  stores, now: T0,
});

// ---- The rules, each on fresh people with access read from the database ----

const ingested: string[] = [];
async function harness(store: OnboardingStore = onboarding): Promise<Harness> {
  return startHarness({
    now: T0,
    onboarding: store,
    startIngest: (_u, id) => { ingested.push(id); },
    userLookup: userLookupWith(pgliteOnboarding(db) as unknown as UserRowsClient),
  });
}
async function person(access = 'approved'): Promise<string> {
  const id = await insertUser(db);
  await db.query('UPDATE users SET access = $2 WHERE id = $1', [id, access]);
  return id;
}
let ids = 0;
/** A fresh clientEntryId (deterministic, unique). */
const newId = () => `aaaaaaaa-0000-4000-8000-${String(++ids).padStart(12, '0')}`;
function answer(h: Harness, userId: string, body: Partial<typeof request> & { clientEntryId?: string }, key?: string) {
  const full = { ...request, clientEntryId: newId(), ...body };
  return h.request('POST', '/v2/onboarding/answers', full, {
    Authorization: `Bearer ${h.asUser(userId)}`, 'Idempotency-Key': key ?? full.clientEntryId,
  });
}
async function rows(userId: string) {
  const { rows: r } = await db.query<{ id: string; content_type: string; content: string; processing_status: string; authorship: string | null; metadata: Record<string, unknown> }>(
    `SELECT id, content_type, content, processing_status, authorship, metadata FROM raw_content WHERE user_id = $1 ORDER BY created_at, id`, [userId],
  );
  return { answers: r.filter((x) => x.content_type === 'onboarding_answer'), profiles: r.filter((x) => x.content_type === 'onboarding_profile') };
}
/** The newest profile, as the brain's first pass picks it (newest created_at). */
async function newestProfile(userId: string): Promise<string | null> {
  const { rows: r } = await db.query<{ content: string }>(
    `SELECT content FROM raw_content WHERE user_id = $1 AND content_type = 'onboarding_profile' ORDER BY created_at DESC LIMIT 1`, [userId],
  );
  return r[0]?.content ?? null;
}
const block = (key: keyof typeof QUESTION_LINES, text: string) => `${QUESTION_LINES[key]}\n${text}`;
const code = (body: unknown) => (body as { error?: { code?: string } }).error?.code;
const data = (body: unknown) => (body as { data: { answer: { id: string; text: string; createdAt: string } } }).data;

test('a new answer: 201 with the answer; one answer row (completed, own words), one profile row (pending); nothing ingested yet', async () => {
  const h = await harness();
  try {
    const u = await person();
    const before = ingested.length;
    const res = await answer(h, u, { text: '  sam, in london.  ' });
    assert.equal(res.status, 201);
    const a = data(res.body).answer;
    assert.deepEqual({ ...a, id: 'x' }, { id: 'x', questionKey: 'name.place', text: 'sam, in london.', given: 'voice', createdAt: request.createdAt });
    const r = await rows(u);
    assert.equal(r.answers.length, 1);
    assert.equal(r.answers[0]!.id, a.id);
    assert.equal(r.answers[0]!.processing_status, 'completed', 'an answer is never left pending (the brain would wait on it)');
    assert.equal(r.answers[0]!.authorship, 'self');
    assert.equal(r.profiles.length, 1);
    assert.equal(r.profiles[0]!.content, block('name.place', 'sam, in london.'));
    assert.equal(r.profiles[0]!.processing_status, 'pending');
    assert.equal(r.profiles[0]!.authorship, 'self');
    assert.deepEqual(ingested.slice(before), [], 'nothing goes to the brain until complete');
  } finally {
    await h.close();
  }
});

test('a replay is 200 with the same answer: still one answer row and one profile row, nothing more ingested', async () => {
  const h = await harness();
  try {
    const u = await person();
    const clientEntryId = newId();
    const first = await answer(h, u, { clientEntryId, text: 'once' });
    assert.equal(first.status, 201);
    const before = ingested.length;
    for (let i = 0; i < 3; i++) {
      const again = await answer(h, u, { clientEntryId: clientEntryId.toUpperCase(), text: 'once' }, clientEntryId);
      assert.equal(again.status, 200);
      assert.deepEqual(again.body, first.body);
    }
    const r = await rows(u);
    assert.equal(r.answers.length, 1);
    assert.equal(r.profiles.length, 1);
    assert.equal(ingested.length, before);
  } finally {
    await h.close();
  }
});

test('the same key with another body is 409 idempotency_mismatch, and nothing is stored', async () => {
  const h = await harness();
  try {
    const u = await person();
    const clientEntryId = newId();
    assert.equal((await answer(h, u, { clientEntryId, text: 'first words' })).status, 201);
    for (const change of [{ text: 'other words' }, { questionKey: 'care.most' }, { given: 'typed' }]) {
      const res = await answer(h, u, { clientEntryId, text: 'first words', ...change });
      assert.equal(res.status, 409, JSON.stringify(change));
      assert.equal(code(res.body), 'idempotency_mismatch');
    }
    const r = await rows(u);
    assert.equal(r.answers.length, 1);
    assert.equal(r.profiles.length, 1);
  } finally {
    await h.close();
  }
});

test('the Idempotency-Key must be the clientEntryId', async () => {
  const h = await harness();
  try {
    const u = await person();
    const missing = await h.request('POST', '/v2/onboarding/answers', { ...request, clientEntryId: newId() }, { Authorization: `Bearer ${h.asUser(u)}` });
    assert.equal(missing.status, 400);
    const other = await answer(h, u, {}, newId());
    assert.equal(other.status, 400);
    assert.equal(code(other.body), 'invalid_request');
    assert.equal((await rows(u)).answers.length, 0);
  } finally {
    await h.close();
  }
});

test('validation: skipped carries no words, words need a given, the key and given are closed lists, 8,000 units at most', async () => {
  const h = await harness();
  try {
    const u = await person();
    const refused: Record<string, unknown>[] = [
      { given: 'skipped', text: 'but i said this' },
      { given: 'voice', text: '' },
      { given: 'typed', text: '   ' },
      { questionKey: 'unknown' },
      { questionKey: 'not.a.key' },
      { given: 'unknown' },
      { text: 'x'.repeat(8_001) },
      { text: 'nul\u0000inside' },
      { createdAt: '2026-10-21T13:02:11.410+01:00' },
      { userId: OTHER },
    ];
    for (const body of refused) {
      const res = await answer(h, u, body as Partial<typeof request>);
      assert.equal(res.status, 400, JSON.stringify(body).slice(0, 80));
      assert.equal(code(res.body), 'invalid_request');
    }
    assert.equal((await rows(u)).answers.length, 0);
    assert.equal((await answer(h, u, { text: 'x'.repeat(8_000) })).status, 201);
    const skipped = await answer(h, u, { questionKey: 'high.low', given: 'skipped', text: '' });
    assert.equal(skipped.status, 201);
    assert.equal(data(skipped.body).answer.text, '');
    const fitted = await newestProfile(u);
    assert.ok(fitted?.startsWith(`${QUESTION_LINES['name.place']}\nxxx`));
    assert.equal(fitted?.length, PROFILE_BUDGET_UNITS, 'fitted to what the episode prompt reads');
    assert.ok(!fitted?.includes(QUESTION_LINES['high.low']), 'a skipped answer is stored but not in the profile');
    const row = (await rows(u)).answers.find((a) => a.content.length === 8_000);
    assert.ok(row, 'the answer row keeps every word');
  } finally {
    await h.close();
  }
});

test('createdAt: older than 90 days is refused; up to 90 days is stored as given; more than 5 minutes ahead is stored as now', async () => {
  const h = await harness();
  try {
    const u = await person();
    const day = 24 * 3_600_000;
    // A phone that held an answer for a month (an outbox wait, an invite wait) is not refused for good.
    const thirtyOne = new Date(T0 - 31 * day).toISOString();
    const late = await answer(h, u, { createdAt: thirtyOne });
    assert.equal(late.status, 201);
    assert.equal(data(late.body).answer.createdAt, thirtyOne, 'kept as given, not clamped');
    const eightyNine = new Date(T0 - 89 * day).toISOString();
    const older = await answer(h, u, { createdAt: eightyNine });
    assert.equal(older.status, 201);
    assert.equal(data(older.body).answer.createdAt, eightyNine);
    const old = await answer(h, u, { createdAt: new Date(T0 - 91 * day).toISOString() });
    assert.equal(old.status, 400);
    assert.equal(code(old.body), 'invalid_request');
    const ahead = await answer(h, u, { createdAt: new Date(T0 + 60 * 60_000).toISOString() });
    assert.equal(ahead.status, 201);
    assert.equal(data(ahead.body).answer.createdAt, new Date(T0).toISOString());
    assert.ok(h.logLines.some((l) => l.includes('"clockSkew":1')));
  } finally {
    await h.close();
  }
});

test('the profile is the latest answer per key, in the questions\' order, each as question line then answer', async () => {
  const h = await harness();
  try {
    const u = await person();
    assert.equal((await answer(h, u, { questionKey: 'people', text: 'my sister.', createdAt: '2026-10-21T13:10:00.000Z' })).status, 201);
    assert.equal((await answer(h, u, { questionKey: 'name.place', text: 'sam.', createdAt: '2026-10-21T13:02:00.000Z' })).status, 201);
    assert.equal((await answer(h, u, { questionKey: 'name.place', text: 'sam, in london.', createdAt: '2026-10-21T13:03:00.000Z' })).status, 201);
    // Sent late by the outbox, but given earlier: not the latest.
    assert.equal((await answer(h, u, { questionKey: 'name.place', text: 'an older draft', createdAt: '2026-10-21T13:01:00.000Z' })).status, 201);
    assert.equal(await newestProfile(u), [block('name.place', 'sam, in london.'), block('people', 'my sister.')].join('\n\n'));
    // Changing an answer and back again still leaves the newest profile right.
    assert.equal((await answer(h, u, { questionKey: 'people', text: 'alex.', createdAt: '2026-10-21T13:11:00.000Z' })).status, 201);
    assert.equal((await answer(h, u, { questionKey: 'people', text: 'my sister.', createdAt: '2026-10-21T13:12:00.000Z' })).status, 201);
    assert.equal(await newestProfile(u), [block('name.place', 'sam, in london.'), block('people', 'my sister.')].join('\n\n'));
  } finally {
    await h.close();
  }
});

test('BE.struggle: a struggle answer is 201 and sits in the profile between on.your.mind and working.on', async () => {
  const h = await harness();
  try {
    const u = await person();
    assert.equal((await answer(h, u, { questionKey: 'working.on', text: 'the app.', createdAt: '2026-10-21T13:06:00.000Z' })).status, 201);
    assert.equal((await answer(h, u, { questionKey: 'on.your.mind', text: 'money.', createdAt: '2026-10-21T13:04:00.000Z' })).status, 201);
    const r = await answer(h, u, { questionKey: 'struggle', text: 'sleep.', createdAt: '2026-10-21T13:05:00.000Z' });
    assert.equal(r.status, 201, JSON.stringify(r.body));
    assert.equal((await rows(u)).answers.filter((x) => (x.metadata as { questionKey?: string }).questionKey === 'struggle').length, 1);
    assert.equal(await newestProfile(u), [block('on.your.mind', 'money.'), block('struggle', 'sleep.'), block('working.on', 'the app.')].join('\n\n'));
  } finally {
    await h.close();
  }
});

test('BE.questions: retired answers are stored and composed after this.week in retired order', async () => {
  const h = await harness();
  try {
    const u = await person();
    for (const questionKey of ['reading.watching', 'how.straight', 'high.low', 'this.week'] as const) {
      const res = await answer(h, u, { questionKey, text: `answer for ${questionKey}` });
      assert.equal(res.status, 201);
      assert.equal(data(res.body).answer.text, `answer for ${questionKey}`);
    }
    const stored = (await rows(u)).answers;
    assert.equal(stored.length, 4);
    assert.ok(stored.some((a) => a.metadata.questionKey === 'high.low' && a.content === 'answer for high.low'));
    const keys = ['this.week', 'high.low', 'how.straight', 'reading.watching'] as const;
    assert.equal(await newestProfile(u), keys.map((key) => block(key, `answer for ${key}`)).join('\n\n'));
  } finally {
    await h.close();
  }
});

test('BE.questions: all ten approved answers compose in the founder\'s order', async () => {
  const keys = ['name.place', 'year.from.now', 'care.most', 'on.your.mind', 'struggle', 'working.on', 'keep.meaning', 'yesterday', 'people', 'this.week'] as const;
  const h = await harness();
  try {
    const u = await person();
    for (const questionKey of [...keys].reverse()) {
      assert.equal((await answer(h, u, { questionKey, text: `answer for ${questionKey}` })).status, 201);
    }
    assert.equal(await newestProfile(u), keys.map((key) => block(key, `answer for ${key}`)).join('\n\n'));
  } finally {
    await h.close();
  }
});

test('two people\'s profiles never mix: each is composed from their own rows only', async () => {
  const h = await harness();
  try {
    const a = await person();
    const b = await person();
    // Same question, same clientEntryId even: still two people's answers.
    const shared = newId();
    assert.equal((await answer(h, a, { clientEntryId: shared, questionKey: 'care.most', text: 'alpha words' })).status, 201);
    assert.equal((await answer(h, b, { clientEntryId: shared, questionKey: 'care.most', text: 'beta words' })).status, 201);
    assert.equal((await answer(h, b, { questionKey: 'name.place', text: 'beta name' })).status, 201);
    assert.equal(await newestProfile(a), block('care.most', 'alpha words'));
    assert.equal(await newestProfile(b), [block('name.place', 'beta name'), block('care.most', 'beta words')].join('\n\n'));
    for (const p of (await rows(a)).profiles) assert.ok(!p.content.includes('beta'));
    for (const p of (await rows(b)).profiles) assert.ok(!p.content.includes('alpha'));
  } finally {
    await h.close();
  }
});

test('long answers: the profile fits what the episode reads, short answers whole, long ones share, never half an emoji', async () => {
  const h = await harness();
  try {
    const u = await person();
    assert.equal((await answer(h, u, { questionKey: 'year.from.now', text: 'y'.repeat(8_000) })).status, 201);
    assert.equal((await answer(h, u, { questionKey: 'on.your.mind', text: '😀'.repeat(4_000) })).status, 201);
    assert.equal((await answer(h, u, { questionKey: 'this.week', text: 'that the call goes well.' })).status, 201);
    const p = (await newestProfile(u))!;
    assert.ok(p.length <= PROFILE_BUDGET_UNITS, `${p.length}`);
    assert.ok(p.endsWith(block('this.week', 'that the call goes well.')), 'the last, short answer is whole');
    assert.ok(p.includes('y…\n\n'), 'a clipped answer says so');
    assert.equal(/[\uD800-\uDBFF](?![\uDC00-\uDFFF])/.test(p), false, 'no emoji split in half');
    const year = p.split('\n\n').find((b) => b.startsWith(QUESTION_LINES['year.from.now']))!;
    const mind = p.split('\n\n').find((b) => b.startsWith(QUESTION_LINES['on.your.mind']))!;
    assert.ok(Math.abs(year.length - QUESTION_LINES['year.from.now'].length - (mind.length - QUESTION_LINES['on.your.mind'].length)) <= 2, 'the two long answers share equally');
  } finally {
    await h.close();
  }
});

test('two compositions landing out of order: the one that saw more answers is the newest profile', async () => {
  const u = await person('member');
  const at = '2026-10-21T13:00:00.000Z';
  const a = await onboarding.saveAnswer({ userId: u, clientEntryId: newId(), questionKey: 'name.place', given: 'typed', text: 'answer a', createdAtIso: at, appVersion: null });
  const onlyA = composeProfile(await onboarding.latestAnswers(u));
  // B arrives strictly later (stamps are millisecond ISO): two arrivals in one millisecond tie, and a tie keeps both pending.
  await new Promise((resolve) => setTimeout(resolve, 5));
  const b = await onboarding.saveAnswer({ userId: u, clientEntryId: newId(), questionKey: 'care.most', given: 'typed', text: 'answer b', createdAtIso: at, appVersion: null });
  assert.equal(a.outcome, 'created');
  assert.equal(b.outcome, 'created');
  const both = composeProfile(await onboarding.latestAnswers(u));
  const save = (p: typeof both) => onboarding.saveProfile({
    userId: u, text: p.text, key: profileKey(p.seenIds, p.text), answers: p.answerIds.length, createdAtIso: p.newestArrival!, nowIso: new Date(T0).toISOString(),
  });
  // B's request writes first; A's partial profile lands last.
  await save(both);
  await save(onlyA);
  const r = await rows(u);
  assert.equal(r.profiles.length, 2);
  assert.equal(await newestProfile(u), both.text);
  assert.deepEqual(r.profiles.map((p) => [p.content === both.text, p.processing_status]), [[false, 'completed'], [true, 'pending']],
    'the older composition is marked completed even though it landed last: only the newest stays pending');
});

for (const skip of [1, 0]) test(`two answers, then answer ${skip + 1} skipped: only the profile without the skipped words stays pending, and complete hands it over`, async () => {
  const h = await harness();
  try {
    const u = await person('approved');
    const before = ingested.length;
    const keys = QUESTION_KEYS.slice(0, 2);
    for (const [i, questionKey] of keys.entries()) {
      assert.equal((await answer(h, u, { questionKey, text: `answer ${i}`, createdAt: new Date(T0 - (2 - i) * 60_000).toISOString() })).status, 201);
    }
    assert.equal((await answer(h, u, { questionKey: keys[skip]!, text: '', given: 'skipped', createdAt: new Date(T0).toISOString() })).status, 201);
    const kept = block(keys[1 - skip]!, `answer ${1 - skip}`);
    let r = await rows(u);
    const pending = r.profiles.filter((p) => p.processing_status === 'pending');
    assert.deepEqual(pending.map((p) => p.content), [kept], 'the row still carrying the skipped words is not left pending');
    assert.equal(await newestProfile(u), kept, 'the newest profile is the one without the skipped words');

    const res = await h.request('POST', '/v2/onboarding/complete', {}, { Authorization: `Bearer ${h.asUser(u)}` });
    assert.equal(res.status, 200);
    await new Promise((resolve) => setImmediate(resolve));
    assert.deepEqual(ingested.slice(before), [pending[0]!.id]);
    r = await rows(u);
    assert.deepEqual(r.profiles.filter((p) => p.processing_status === 'pending').map((p) => p.id), [pending[0]!.id]);
  } finally {
    await h.close();
  }
});

test('words then every answer skipped: the earlier profile is retired, complete starts no ingest', async () => {
  const h = await harness();
  try {
    const u = await person('approved');
    const before = ingested.length;
    const keys = QUESTION_KEYS.slice(0, 2);
    for (const [i, questionKey] of keys.entries()) {
      assert.equal((await answer(h, u, { questionKey, text: `answer ${i}`, createdAt: new Date(T0 - (2 - i) * 60_000).toISOString() })).status, 201);
    }
    let r = await rows(u);
    assert.deepEqual(r.profiles.map((p) => p.processing_status), ['completed', 'pending']);
    for (const questionKey of keys) {
      assert.equal((await answer(h, u, { questionKey, text: '', given: 'skipped', createdAt: new Date(T0).toISOString() })).status, 201);
    }
    r = await rows(u);
    // Skipping the first question re-composed a profile of the second answer alone (row 3); skipping the second left no words: no row 4.
    assert.equal(r.profiles.length, 3, 'no words, no new profile row');
    assert.deepEqual(r.profiles.map((p) => p.processing_status), ['completed', 'completed', 'completed'],
      'the profile from the earlier words is retired: the brain must not wait on words the person took back');

    const res = await h.request('POST', '/v2/onboarding/complete', {}, { Authorization: `Bearer ${h.asUser(u)}` });
    assert.equal(res.status, 200);
    assert.deepEqual(res.body, { success: true, data: { access: { state: 'member' } } });
    await new Promise((resolve) => setImmediate(resolve));
    r = await rows(u);
    assert.equal(r.answers.length, 4);
    assert.deepEqual(r.profiles.map((p) => p.processing_status), ['completed', 'completed', 'completed']);
    assert.deepEqual(ingested.slice(before), [], 'nothing to hand over');
  } finally {
    await h.close();
  }
});

test('a profile that failed to store is made on the retry, once', async () => {
  let fail = true;
  const flaky: OnboardingStore = {
    ...onboarding,
    saveProfile: (input) => {
      if (fail) {
        fail = false;
        return Promise.reject(new Error('database went away'));
      }
      return onboarding.saveProfile(input);
    },
  };
  const h = await harness(flaky);
  try {
    const u = await person();
    const clientEntryId = newId();
    const first = await answer(h, u, { clientEntryId, text: 'kept' });
    assert.equal(first.status, 500);
    assert.equal((await rows(u)).profiles.length, 0);
    const retry = await answer(h, u, { clientEntryId, text: 'kept' });
    assert.equal(retry.status, 200);
    const r = await rows(u);
    assert.equal(r.answers.length, 1);
    assert.equal(r.profiles.length, 1);
    assert.equal(r.profiles[0]!.content, block('name.place', 'kept'));
  } finally {
    await h.close();
  }
});

test('no log line holds the words or a question\'s line', async () => {
  const h = await harness();
  try {
    const u = await person();
    const words = 'zebra-crossing-secret';
    await answer(h, u, { questionKey: 'keep.meaning', text: words });
    const id = newId();
    await answer(h, u, { clientEntryId: id, questionKey: 'keep.meaning', text: words });
    await answer(h, u, { clientEntryId: id, questionKey: 'keep.meaning', text: `${words} changed` });
    await answer(h, u, { given: 'skipped', text: words });
    assert.ok(h.logLines.length >= 4);
    for (const line of h.logLines) {
      assert.ok(!line.includes('zebra'), 'no words');
      assert.ok(!line.includes(QUESTION_LINES['keep.meaning']), 'no question line');
      assert.ok(!line.includes('keep.meaning'), 'not even the key');
    }
  } finally {
    await h.close();
  }
});

test('nine answers start no ingest; complete starts one, of the newest profile row; a second complete starts none', async () => {
  const h = await harness();
  try {
    const u = await person('approved');
    const before = ingested.length;
    const keys = QUESTION_KEYS.slice(0, 9);
    for (const [i, questionKey] of keys.entries()) {
      const res = await answer(h, u, { questionKey, text: `answer ${i}`, createdAt: new Date(T0 - (9 - i) * 60_000).toISOString() });
      assert.equal(res.status, 201);
    }
    let r = await rows(u);
    assert.equal(r.answers.length, 9, 'every answer row is stored');
    assert.equal(r.profiles.length, 9, 'the profile is re-composed per answer, so it is current when complete arrives');
    assert.deepEqual(ingested.slice(before), [], 'answering starts no ingest');
    assert.deepEqual(r.profiles.map((p) => p.processing_status), [...Array<string>(8).fill('completed'), 'pending'],
      'only the newest profile row is pending: the brain counts a pending row as unread and would wait on the older ones');

    const send = () => h.request('POST', '/v2/onboarding/complete', {}, { Authorization: `Bearer ${h.asUser(u)}` });
    const first = await send();
    assert.equal(first.status, 200);
    assert.deepEqual(first.body, { success: true, data: { access: { state: 'member' } } });
    await new Promise((resolve) => setImmediate(resolve));
    r = await rows(u);
    assert.equal(r.profiles.length, 9, 'complete stores no new profile row: the newest is already composed');
    const newest = (await db.query<{ id: string }>(
      `SELECT id FROM raw_content WHERE user_id = $1 AND content_type = 'onboarding_profile' ORDER BY created_at DESC LIMIT 1`, [u],
    )).rows[0]!.id;
    assert.deepEqual(ingested.slice(before), [newest], 'complete starts exactly one ingest, of the newest profile row');
    assert.equal(await newestProfile(u), keys.map((k, i) => block(k, `answer ${i}`)).join('\n\n'));
    assert.deepEqual(r.profiles.filter((p) => p.processing_status === 'pending').map((p) => p.id), [newest],
      'after complete, the one row handed off is the only pending profile row');

    const again = await send();
    assert.equal(again.status, 200);
    assert.deepEqual(again.body, first.body);
    await new Promise((resolve) => setImmediate(resolve));
    assert.deepEqual(ingested.slice(before), [newest], 'a second complete starts none');
    assert.equal((await rows(u)).profiles.length, 9);
  } finally {
    await h.close();
  }
});

test('the profile is stored before approved -> member: a failed store leaves the person approved, and the retry hands the profile over', async () => {
  let failStores = false;
  const flaky: OnboardingStore = {
    ...onboarding,
    saveProfile: (input) => (failStores ? Promise.reject(new Error('profile store down')) : onboarding.saveProfile(input)),
  };
  const h = await harness(flaky);
  try {
    const u = await person('approved');
    const before = ingested.length;
    assert.equal((await answer(h, u, { questionKey: 'name.place', text: 'sam, in london.' })).status, 201);
    const send = () => h.request('POST', '/v2/onboarding/complete', {}, { Authorization: `Bearer ${h.asUser(u)}` });

    failStores = true;
    const first = await send();
    assert.equal(first.status, 500);
    await new Promise((resolve) => setImmediate(resolve));
    const access = (await db.query<{ access: string }>('SELECT access FROM users WHERE id = $1', [u])).rows[0]!.access;
    assert.equal(access, 'approved', 'nothing moved: the flip comes after the profile is stored');
    assert.deepEqual(ingested.slice(before), [], 'nothing handed over');

    failStores = false;
    const retry = await send();
    assert.equal(retry.status, 200);
    assert.deepEqual(retry.body, { success: true, data: { access: { state: 'member' } } });
    await new Promise((resolve) => setImmediate(resolve));
    const r = await rows(u);
    assert.equal(r.profiles.length, 1);
    assert.deepEqual(ingested.slice(before), [r.profiles[0]!.id], 'the retry is the call that moved them, and it hands the profile over');
  } finally {
    await h.close();
  }
});

test('answers the brain kept from the chat are in the profile complete hands over, latest per question, beside the fixed ones and nobody else\'s', async () => {
  const h = await harness();
  const kept = (userId: string, questionKey: string, question: string, text: string, at: string, source = 'onboarding_chat') => db.query(
    `INSERT INTO raw_content (user_id, content_type, content, created_at, metadata, processing_status, authorship) VALUES ($1, 'onboarding_answer', $2, $3, $4, 'completed', 'self')`,
    [userId, text, at, JSON.stringify({ source, questionKey, question, given: 'voice', turn_id: at })],
  );
  try {
    // only the chat: before, there was no profile text, so complete retired whatever was waiting and handed over nothing
    const chatOnly = await person('approved');
    const other = await person('approved');
    await kept(chatOnly, 'base:now', "What's taking up most of your head?", 'a launch', '2026-10-21T22:00:00Z');
    await kept(chatOnly, 'q:1', 'Who knows you want\nto make furniture?', 'only priya', '2026-10-21T22:01:00Z');
    await kept(chatOnly, 'base:now', "What's taking up most of your head?", 'the launch, still', '2026-10-21T22:02:00Z');
    await kept(chatOnly, 'q:2', 'not from the chat', 'elsewhere', '2026-10-21T22:03:00Z', 'something_else');
    await kept(other, 'q:1', 'Who else?', 'words of another person', '2026-10-21T22:04:00Z');
    const before = ingested.length;
    assert.equal((await h.request('POST', '/v2/onboarding/complete', {}, { Authorization: `Bearer ${h.asUser(chatOnly)}` })).status, 200);
    await new Promise((resolve) => setImmediate(resolve));
    const mine = await rows(chatOnly);
    assert.equal(mine.profiles.length, 1);
    assert.equal(mine.profiles[0]!.content, "Who knows you want to make furniture?\nonly priya\n\nWhat's taking up most of your head?\nthe launch, still");
    assert.equal(ingested.length, before + 1);

    // both: the last fixed question no longer replaces the chat
    const both = await person('approved');
    await kept(both, 'q:1', 'Who knows?', 'only priya', '2026-10-21T22:00:00Z');
    assert.equal((await answer(h, both, { questionKey: 'this.week', text: 'finish the chair', given: 'typed' })).status, 201);
    assert.equal((await rows(both)).profiles.at(-1)!.content, `${QUESTION_LINES['this.week']}\nfinish the chair\n\nWho knows?\nonly priya`);
  } finally {
    await h.close();
  }
});

test('complete with nothing but skipped answers starts none', async () => {
  const h = await harness();
  try {
    const u = await person('approved');
    const before = ingested.length;
    for (const questionKey of QUESTION_KEYS.slice(0, 3)) {
      assert.equal((await answer(h, u, { questionKey, text: '', given: 'skipped' })).status, 201);
    }
    const res = await h.request('POST', '/v2/onboarding/complete', {}, { Authorization: `Bearer ${h.asUser(u)}` });
    assert.equal(res.status, 200);
    assert.deepEqual(res.body, { success: true, data: { access: { state: 'member' } } });
    await new Promise((resolve) => setImmediate(resolve));
    const r = await rows(u);
    assert.equal(r.answers.length, 3);
    assert.equal(r.profiles.length, 0, 'no profile text, no profile row');
    assert.deepEqual(ingested.slice(before), []);
  } finally {
    await h.close();
  }
});

test('complete: approved becomes member; again is the same 200; member and staff stay; waitlisted is 403', async () => {
  const h = await harness();
  try {
    const send = (u: string) => h.request('POST', '/v2/onboarding/complete', {}, { Authorization: `Bearer ${h.asUser(u)}` });
    const access = async (u: string) => (await db.query<{ access: string }>('SELECT access FROM users WHERE id = $1', [u])).rows[0]!.access;

    const approved = await person('approved');
    for (let i = 0; i < 2; i++) {
      const res = await send(approved);
      assert.equal(res.status, 200);
      assert.deepEqual(res.body, { success: true, data: { access: { state: 'member' } } });
    }
    assert.equal(await access(approved), 'member');

    const member = await person('member');
    assert.deepEqual((await send(member)).body, { success: true, data: { access: { state: 'member' } } });
    assert.equal(await access(member), 'member');

    const staff = await person('staff');
    assert.deepEqual((await send(staff)).body, { success: true, data: { access: { state: 'staff' } } });
    assert.equal(await access(staff), 'staff', 'only approved moves');

    const waitlisted = await person('waitlisted');
    const refused = await send(waitlisted);
    assert.equal(refused.status, 403);
    assert.equal(code(refused.body), 'invite_required');
    assert.equal(await access(waitlisted), 'waitlisted');
  } finally {
    await h.close();
  }
});
