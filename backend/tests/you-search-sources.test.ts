/**
 * Y.live-steps (change 17, F110): `POST /v2/you/search/sources` over the brain's
 * fast `POST /search/sources`: the sources found so far, with real names and no
 * numbers, while the answer is still being written. Layers 2 and 4.
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { DOOR_LOG_FIELDS } from '../src/utils/log.js';
import { BrainFound, FoundResponse, mapFound, MAX_SOURCES } from '../src/you/search-map.js';
import type { YouStore } from '../src/you/store.js';
import { doorSuite } from './support/door-suite.js';
import { startHarness, type AgentReply, type Harness } from './support/harness.js';

const FIXTURES = join(__dirname, '..', '..', 'docs', 'team', 'contracts', 'fixtures', '05');
const fixture = (file: string) => JSON.parse(readFileSync(join(FIXTURES, file), 'utf8')) as { success: true; data: unknown };

const USER = '11111111-1111-4111-8111-111111111111';
const request = fixture('search.request.json') as unknown as { query: string; clientSearchId: string };
const ROUTE = 'POST /search/sources';
const PATH = '/v2/you/search/sources';
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

/** The brain's fast list as it answers today: SearchHit rows (kind, id, snippet, happened_at, score), best first. */
const hits = () => ({
  query: request.query,
  sources: [
    { kind: 'item', id: id(606), snippet: 'no running again, too late after board prep', happened_at: '2026-10-20T19:04:00.000Z', score: 0.9 },
    { kind: 'item', id: id(611), snippet: '# Untitled document\n\nWeek 1: three easy runs', happened_at: '2026-09-14T08:00:00.000Z', score: 0.7 },
    { kind: 'answer', id: id(702), snippet: 'what do you reliably avoid or skip? evening runs after work', happened_at: '2026-10-18', score: 0.5 },
    { kind: 'saved', id: id(901), snippet: 'a beginner\'s half marathon plan', happened_at: null, score: 0.4 },
  ],
});

const CONTENT_TYPES = new Map<string, string | null>([[id(606), 'journal_entry'], [id(611), 'google_docs']]);
const TITLES = new Map<string, string>([[id(611), 'Half marathon training plan']]);
const fakeStore = (): YouStore => ({
  async owner() { return null; },
  async contentTypes(_userId, ids) { return new Map(ids.filter((i) => CONTENT_TYPES.has(i)).map((i) => [i, CONTENT_TYPES.get(i)!])); },
  async storedTitles(_userId, ids) { return new Map(ids.filter((i) => TITLES.has(i)).map((i) => [i, TITLES.get(i)!])); },
});

async function withDoor(fn: (h: Harness, auth: Record<string, string>) => Promise<void>, reply: () => AgentReply = () => ({ status: 200, body: hits() })) {
  const h = await startHarness({ agentRoutes: { [ROUTE]: reply }, you: fakeStore() });
  try { await fn(h, { Authorization: `Bearer ${h.asUser(USER)}` }); } finally { await h.close(); }
}
const code = (body: unknown) => (body as { error: { code: string } }).error.code;

test('the fast list matches search.sources.json: real names, kind words, no numbers, no snippets; the brain gets the token\'s user and the question', () => withDoor(async (h, auth) => {
  const res = await h.request('POST', PATH, request, auth);
  assert.equal(res.status, 200);
  assert.deepEqual((res.body as { data: unknown }).data, fixture('search.sources.json').data);
  assert.doesNotThrow(() => FoundResponse.parse((res.body as { data: unknown }).data));
  assert.deepEqual(h.agentCalls.map((c) => [c.method, c.path, c.body]), [['POST', '/search/sources', { userId: USER, q: request.query }]]);
}));

test('no model is called and nothing is spent: the answer route is never touched, and it needs no idempotency key', () => withDoor(async (h, auth) => {
  await h.request('POST', PATH, request, auth);
  await h.request('POST', PATH, request, auth);
  assert.deepEqual(h.agentCalls.map((c) => c.path), ['/search/sources', '/search/sources']);
}));

test('nothing found is an empty list with count 0, not an error', () => withDoor(async (h, auth) => {
  const res = await h.request('POST', PATH, request, auth);
  assert.deepEqual((res.body as { data: unknown }).data, { found: { id: request.clientSearchId, count: 0, sources: [] } });
}, () => ({ status: 200, body: { query: request.query, sources: [] } })));

test('a client userId, an empty question and a missing id are refused before the brain', () => withDoor(async (h, auth) => {
  for (const body of [{ ...request, userId: USER }, { ...request, query: '  ' }, { query: 'q' }, { ...request, query: 'x'.repeat(201) }]) {
    const res = await h.request('POST', PATH, body, auth);
    assert.equal(res.status, 400);
    assert.equal(code(res.body), 'invalid_request');
  }
  assert.deepEqual(h.agentCalls, []);
}));

test('a brain answer of another shape is internal, with none of its words; the log line has counts only', async () => {
  await withDoor(async (h, auth) => {
    const res = await h.request('POST', PATH, request, auth);
    assert.equal(res.status, 500);
    assert.equal(JSON.stringify([res.body, h.logLines]).includes('private brain words'), false);
  }, () => ({ status: 200, body: { sources: 'private brain words' } }));
  await withDoor(async (h, auth) => {
    await h.request('POST', PATH, request, auth);
    const line = JSON.parse(h.logLines.find((l) => l.includes('you.search.sources'))!) as Record<string, unknown>;
    assert.equal(line.door, 'you.search.sources');
    for (const key of Object.keys(line)) assert.ok((DOOR_LOG_FIELDS as readonly string[]).includes(key), `unexpected log field ${key}`);
    const text = JSON.stringify(h.logLines);
    for (const word of ['running', 'board prep', 'Half marathon', 'evening runs']) assert.equal(text.includes(word), false, `the log carries "${word}"`);
  });
});

test('mapFound: at most 15, a full timestamp becomes a day, unknowns are counted, and a title is never empty or "unknown"', () => {
  const many = BrainFound.parse({ sources: Array.from({ length: 20 }, (_, i) => ({ kind: i === 0 ? 'weird' : 'item', id: id(i + 1), snippet: i === 1 ? '' : `line ${i}`, happened_at: i === 2 ? 'not a date' : '2026-10-20T10:00:00Z' })) });
  const { found, dropped } = mapFound(many, { clientSearchId: request.clientSearchId, contentTypes: new Map([[id(2), 'voice_recording']]) });
  assert.equal(found.count, MAX_SOURCES);
  assert.equal(found.sources.length, MAX_SOURCES);
  assert.equal(found.sources[1]!.title, 'voice note');
  assert.equal(found.sources[1]!.date, '2026-10-20');
  assert.equal('date' in found.sources[2]!, false);
  assert.equal(dropped, 1 + 13); // one unknown kind, thirteen entries with no content type
  for (const s of found.sources) {
    assert.ok(s.title.length > 0 && s.title !== 'unknown' && s.kindLabel !== 'unknown');
    assert.equal('snippet' in s, false);
    assert.equal('n' in s, false);
  }
});

doorSuite({
  method: 'POST',
  path: PATH,
  bucket: 'read',
  validBody: request,
  invalid: { body: { query: '', clientSearchId: request.clientSearchId } },
  agent: { route: ROUTE, ok: () => ({ status: 200, body: hits() }) },
  expect: () => fixture('search.sources.json').data,
  stores: () => ({ you: fakeStore() }),
});
