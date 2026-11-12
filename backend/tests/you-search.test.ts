/**
 * BE5.ask acceptance: `POST /v2/you/search` over the brain's
 * `POST /search/answer` (contract 05 §6; scopes/BE5.ask.md). The brain is the
 * harness's fake agent; the store is a fake `YouStore`.
 *
 *   (a) the search.found scene maps to fixtures/05/search.found.v1.json exactly
 *   (b) each abstain string gives its reason; a model "why" is ownWordsOnly
 *   (c) replay: same key, one brain call; another query is idempotency_mismatch; 11 minutes later it calls again
 *   (d) a missing or non-matching Idempotency-Key is invalid_request; (d2) the phone's casing passes; (d3) a mixed-case retry replays
 *   (e) brain 429 with spentUsd is spend_limited; a hang is upstream_timeout
 *   (f) the log line has the kit's fields only and none of the person's words
 *   (g) the door suite
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { doorSuite } from './support/door-suite.js';
import { startHarness, type AgentReply, type Harness } from './support/harness.js';
import { DOOR_LOG_FIELDS } from '../src/utils/log.js';
import { searchReplay } from '../src/you/search-replay.js';
import type { YouStore } from '../src/you/store.js';

const FIXTURES = join(__dirname, '..', '..', 'docs', 'team', 'contracts', 'fixtures', '05');
const fixture = (file: string) => JSON.parse(readFileSync(join(FIXTURES, file), 'utf8')) as { success: true; data: unknown };

const USER = '11111111-1111-4111-8111-111111111111';
const request = fixture('search.request.json') as unknown as { query: string; clientSearchId: string };
const KEY = request.clientSearchId;
// The fixture's id is all digits; an id with hex letters makes the upper and lower spellings really differ.
const LETTERED = '0000abcd-0000-4000-8000-00000000beef';
const ROUTE = 'POST /search/answer';
const MINUTE = 60 * 1000;

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

/** The search.found scene as the brain shapes it today: kept sentences joined raw with their [n] markers, kinds item/answer. */
const foundScene = () => ({
  query: request.query,
  summary: 'you signed up for the half in march on 2 september[4]. since mid october, runs have stopped on days with late meetings[1][2]. evening runs may be the ones you skip most[3].',
  abstained: false,
  sources: [
    { n: 1, kind: 'item', id: id(606), date: '2026-10-20', snippet: 'no running again, too late after board prep' },
    { n: 2, kind: 'item', id: id(605), date: '2026-10-20', snippet: 'board prep until 8' },
    { n: 3, kind: 'answer', id: id(702), date: '2026-10-18', snippet: 'what do you reliably avoid or skip? evening runs after work' },
    { n: 4, kind: 'item', id: id(608), date: '2026-09-02', snippet: 'i am going to run the half in march' },
  ],
  cut: [],
});
const abstainScene = (summary: string, sources: unknown[] = []) => ({ query: request.query, summary, abstained: true, sources, cut: [] });

const CONTENT_TYPES = new Map<string, string | null>([[id(606), 'journal_entry'], [id(605), 'calendar'], [id(608), 'journal_entry']]);
const fakeStore = (): YouStore & { calls: number } => ({
  calls: 0,
  async owner() { return null; },
  async contentTypes(_userId, ids) {
    this.calls++;
    return new Map(ids.filter((i) => CONTENT_TYPES.has(i)).map((i) => [i, CONTENT_TYPES.get(i)!]));
  },
});

const quickTimer = (fire: () => void, ms: number) => {
  const t = setTimeout(fire, Math.min(ms, 500));
  return () => clearTimeout(t);
};

async function withDoor(fn: (h: Harness, auth: Record<string, string>) => Promise<void>, reply: () => AgentReply = () => ({ status: 200, body: foundScene() }), opts: { quickTimeouts?: boolean } = {}) {
  searchReplay.clear();
  const h = await startHarness({ agentRoutes: { [ROUTE]: reply }, you: fakeStore(), ...(opts.quickTimeouts ? { agentTimer: quickTimer } : {}) });
  try {
    await fn(h, { Authorization: `Bearer ${h.asUser(USER)}` });
  } finally {
    await h.close();
  }
}

const post = (h: Harness, auth: Record<string, string>, body: unknown = request, key: string | null = KEY) =>
  h.request('POST', '/v2/you/search', body, { ...auth, ...(key !== null ? { 'Idempotency-Key': key } : {}) });
const code = (body: unknown) => (body as { error?: { code?: string } }).error?.code;
const searchOf = (body: unknown) => (body as { data: { search: Record<string, unknown> } }).data.search;

test('(a) the search.found scene maps to search.found.v1.json exactly, and the brain gets the token\'s user and the query', () => withDoor(async (h, auth) => {
  const res = await post(h, auth);
  assert.equal(res.status, 200);
  assert.deepEqual((res.body as { data: unknown }).data, fixture('search.found.v1.json').data);
  assert.deepEqual(h.agentCalls.map((c) => [c.method, c.path, c.body]), [['POST', '/search/answer', { userId: USER, q: request.query }]]);
}));

test('(b) each abstain string gives its reason, no sentences, guessCount 0', async () => {
  const cases: Array<[string, unknown[], string]> = [
    ['Nothing in your bank speaks to this yet.', [], 'nothingFound'],
    ['The answer could not be written this time; the sources are below.', foundScene().sources.slice(0, 1), 'couldNotWrite'],
    ['Nothing in your bank really answers this.', foundScene().sources.slice(0, 1), 'notAnswered'],
  ];
  for (const [text, sources, reason] of cases) {
    await withDoor(async (h, auth) => {
      const s = searchOf((await post(h, auth)).body);
      assert.equal(s.outcome, 'abstained');
      assert.deepEqual(s.sentences, []);
      assert.equal(s.guessCount, 0);
      assert.deepEqual(s.abstain, { reason });
    }, () => ({ status: 200, body: abstainScene(text, sources) }));
  }
  await withDoor(async (h, auth) => {
    const nothing = fixture('search.abstained.nothing.json').data as { search: { id: string; query: string } };
    const res = await post(h, auth, { query: nothing.search.query, clientSearchId: nothing.search.id }, nothing.search.id);
    assert.deepEqual((res.body as { data: unknown }).data, nothing);
  }, () => ({ status: 200, body: abstainScene('Nothing in your bank speaks to this yet.') }));
  await withDoor(async (h, auth) => {
    const s = searchOf((await post(h, auth)).body);
    assert.deepEqual(s.abstain, { reason: 'ownWordsOnly', why: 'this reads as a feeling, and none of your own words speak to it.' });
    assert.deepEqual(s.sentences, []);
  }, () => ({ status: 200, body: abstainScene('This reads as a feeling, and none of your own words speak to it.', foundScene().sources.slice(0, 1)) }));
});

test('(c) replay: one brain call per key; another query is idempotency_mismatch; 11 minutes later it calls again', () => withDoor(async (h, auth) => {
  const first = await post(h, auth);
  const again = await post(h, auth);
  assert.equal(again.status, 200);
  assert.deepEqual(again.body, first.body);
  assert.equal(h.agentCalls.length, 1);
  const other = await post(h, auth, { ...request, query: 'a different question' });
  assert.equal(other.status, 409);
  assert.equal(code(other.body), 'idempotency_mismatch');
  assert.equal(h.agentCalls.length, 1);
  h.clock.now += 11 * MINUTE;
  const later = await post(h, auth);
  assert.equal(later.status, 200);
  assert.equal(h.agentCalls.length, 2);
}));

test('(d) a missing or non-matching Idempotency-Key is invalid_request, before the brain', () => withDoor(async (h, auth) => {
  for (const key of [null, id(999)]) {
    const res = await post(h, auth, request, key);
    assert.equal(res.status, 400);
    assert.equal(code(res.body), 'invalid_request');
  }
  assert.equal(h.agentCalls.length, 0);
}));

test('(d2) the phone\'s real form passes: uppercase id in the body, lowercase key in the header', () => withDoor(async (h, auth) => {
  const upper = { ...request, clientSearchId: LETTERED.toUpperCase() };
  const res = await post(h, auth, upper, LETTERED);
  assert.equal(res.status, 200);
  assert.equal(h.agentCalls.length, 1);
}));

test('(d3) a retry that spells the id in another case replays, one brain call, and search.id is the lowercase id', () => withDoor(async (h, auth) => {
  const first = await post(h, auth, { ...request, clientSearchId: LETTERED.toUpperCase() }, LETTERED);
  const again = await post(h, auth, { ...request, clientSearchId: LETTERED }, LETTERED.toUpperCase());
  assert.equal(first.status, 200);
  assert.equal(again.status, 200);
  assert.deepEqual(again.body, first.body);
  assert.equal(searchOf(first.body).id, LETTERED);
  assert.equal(h.agentCalls.length, 1);
}));

test('(e) brain 429 with spentUsd is spend_limited; a hang is upstream_timeout', async () => {
  await withDoor(async (h, auth) => {
    const res = await post(h, auth);
    assert.equal(res.status, 429);
    assert.equal(code(res.body), 'spend_limited');
  }, () => ({ status: 429, body: { error: 'spend_limited', spentUsd: 5.1 } }));
  await withDoor(async (h, auth) => {
    const res = await post(h, auth);
    assert.equal(res.status, 504);
    assert.equal(code(res.body), 'upstream_timeout');
  }, () => 'hang', { quickTimeouts: true });
});

test('(f) the log line has the kit\'s fields only and none of the person\'s words', () => withDoor(async (h, auth) => {
  await post(h, auth);
  const line = JSON.parse(h.logLines.find((l) => l.includes('you.search'))!) as Record<string, unknown>;
  assert.equal(line.door, 'you.search');
  assert.equal(line.status, 200);
  for (const key of Object.keys(line)) assert.ok((DOOR_LOG_FIELDS as readonly string[]).includes(key), `unexpected log field ${key}`);
  const text = JSON.stringify(h.logLines);
  for (const word of ['running', 'board prep', 'half in march', 'late meetings', 'evening runs']) assert.equal(text.includes(word), false, `the log carries "${word}"`);
}));

doorSuite({
  method: 'POST',
  path: '/v2/you/search',
  bucket: 'expensive',
  validBody: request,
  headers: { 'Idempotency-Key': KEY },
  invalid: { body: { query: '', clientSearchId: KEY } },
  agent: { route: ROUTE, ok: () => ({ status: 200, body: foundScene() }) },
  expect: () => fixture('search.found.v1.json').data,
  setup: () => { searchReplay.clear(); },
  stores: () => ({ you: fakeStore() }),
});
