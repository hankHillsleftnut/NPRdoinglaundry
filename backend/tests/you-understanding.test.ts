import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { request } from 'node:http';
import test from 'node:test';
import { doorSuite } from './support/door-suite.js';
import { startHarness, type Harness } from './support/harness.js';
import { understandingCache, forgetUnderstanding } from '../src/you/understanding-cache.js';
import { DOOR_LOG_FIELDS } from '../src/utils/log.js';
import { DOOR_ERRORS } from '../src/doors/errors.js';

const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const PATH = '/v2/you/understanding';
const fixture = (file: string) => JSON.parse(readFileSync(join(__dirname, '../../docs/team/contracts/fixtures/05', file), 'utf8'));

/** Invented contract fixtures, expressed as the brain's read contract. */
function scene(dayone = false) {
  const understanding = fixture(dayone ? 'understanding.dayone.json' : 'understanding.json').data.understanding;
  return {
    userId: USER, asOf: understanding.asOf,
    answers: understanding.areas.flatMap((area: { id: string; answers: Array<Record<string, unknown>> }) => area.answers.map((row) => ({
      kind: 'answer', id: row.id, questionId: row.questionId, question: 'Third person private question',
      domainId: area.id, answer: row.answer, confidence: row.questionId === 6 ? 0.85 : row.questionId === 9 ? 0.6 : 0.3,
      sources: row.sourceCount, confirmed: row.confirmed, register: row.isGuess ? 'asked' : 'stated', lastMovedAt: null,
    }))),
    silent: understanding.areas.filter((a: { silent: boolean }) => a.silent).map((a: { id: string }) => ({ domainId: a.id === 'inTheWay' ? 'in_the_way' : a.id, label: 'private label' })),
    patterns: [], whys: [], goals: [], shifts: [], time: {},
    letter: understanding.letter,
    moves: { since: dayone ? null : '2026-10-14T08:00:00Z', items: dayone ? [] : [704, 705].map((n) => ({ answerId: `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`, questionId: n === 704 ? 9 : 23, before: null, after: 0.6, isNew: false, newSupporting: 1, newContradicting: 0, evidenceIds: [] })) },
  };
}
const ok = () => ({ status: 200, body: scene() });
const calls = (h: Harness) => h.agentCalls.filter((c) => c.path.startsWith('/understanding/'));
async function withDoor(fn: (h: Harness, auth: Record<string, string>) => Promise<void>) {
  understandingCache.clear();
  const h = await startHarness({ agentRoutes: { [`GET /understanding/${USER}`]: ok }, agentTimer: (fire, ms) => { const timer = setTimeout(fire, Math.min(ms, 500)); return () => clearTimeout(timer); } });
  try { await fn(h, { Authorization: `Bearer ${h.asUser(USER)}` }); } finally { await h.close(); }
}
doorSuite({ method: 'GET', path: PATH, bucket: 'read', invalid: { query: 'userId=other' }, agent: { route: `GET /understanding/${USER}`, ok }, expect: () => fixture('understanding.json').data, setup: () => understandingCache.clear() });

for (const dayone of [false, true]) test(`understanding maps the ${dayone ? 'dayone' : 'populated'} fixture`, () => withDoor(async (h, auth) => {
  h.setAgent({ [`GET /understanding/${USER}`]: () => ({ status: 200, body: scene(dayone) }) });
  const res = await h.request('GET', PATH, undefined, auth);
  assert.equal(res.status, 200);
  assert.deepEqual(res.body, fixture(dayone ? 'understanding.dayone.json' : 'understanding.json'));
}));

test('five-minute cache is per user and forget clears only that user', () => withDoor(async (h, auth) => {
  await h.request('GET', PATH, undefined, auth);
  await h.request('GET', PATH, undefined, auth);
  assert.equal(calls(h).length, 1);
  h.clock.now += 301_000;
  await h.request('GET', PATH, undefined, auth);
  assert.equal(calls(h).length, 2);
  h.setAgent({ [`GET /understanding/${USER}`]: ok, [`GET /understanding/${OTHER}`]: () => ({ status: 200, body: { ...scene(true), userId: OTHER } }) });
  const otherAuth = { Authorization: `Bearer ${h.asUser(OTHER)}` };
  assert.deepEqual((await h.request('GET', PATH, undefined, otherAuth)).body, fixture('understanding.dayone.json'));
  assert.equal(calls(h).length, 3);
  forgetUnderstanding(USER);
  await h.request('GET', PATH, undefined, auth);
  await h.request('GET', PATH, undefined, otherAuth);
  assert.deepEqual(calls(h).map((c) => c.path), [USER, USER, OTHER, USER].map((u) => `/understanding/${u}`));
}));

test('token owns the read; any query is refused even on a cache hit', () => withDoor(async (h, auth) => {
  await h.request('GET', PATH, undefined, auth);
  for (const query of [`userId=${OTHER}`, 'extra=yes']) {
    const res = await h.request('GET', `${PATH}?${query}`, undefined, auth);
    assert.equal(res.status, 400);
    assert.equal((res.body as { error: { code: string } }).error.code, 'invalid_request');
  }
  assert.deepEqual(calls(h).map((c) => c.path), [`/understanding/${USER}`]);
}));

test('a GET body cannot supply a userId', () => withDoor(async (h, auth) => {
  // fetch forbids GET bodies; use HTTP directly to exercise this malformed client request.
  const body = JSON.stringify({ userId: OTHER });
  const res = await new Promise<{ status: number | undefined; body: unknown }>((resolve, reject) => {
    const req = request(`${h.url}${PATH}`, { method: 'GET', headers: { ...auth, 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(body) } }, (reply) => {
      let text = '';
      reply.setEncoding('utf8');
      reply.on('data', (chunk: string) => { text += chunk; });
      reply.on('end', () => { try { resolve({ status: reply.statusCode, body: JSON.parse(text) }); } catch (err) { reject(err); } });
      reply.on('error', reject);
    });
    req.on('error', reject);
    req.end(body);
  });
  assert.equal(res.status, 400);
  assert.equal((res.body as { error: { code: string } }).error.code, 'invalid_request');
  assert.equal(calls(h).length, 0);
}));

for (const [reply, status, code] of [[{ status: 500, body: { error: 'private upstream words' } }, 502, 'upstream_unavailable'], ['hang', 504, 'upstream_timeout'], [{ status: 404 }, 404, 'not_found']] as const) {
  test(`brain failure maps to ${code} with envelope only`, () => withDoor(async (h, auth) => {
    h.setAgent({ [`GET /understanding/${USER}`]: () => reply });
    const res = await h.request('GET', PATH, undefined, auth);
    assert.equal(res.status, status);
    assert.deepEqual(res.body, { success: false, error: { code, message: DOOR_ERRORS[code].message } });
  }));
}

test('invalid brain shape answers internal and is never cached', () => withDoor(async (h, auth) => {
  h.setAgent({ [`GET /understanding/${USER}`]: () => ({ status: 200, body: { ...scene(), answers: 'private invalid content' } }) });
  for (let i = 0; i < 2; i++) {
    const res = await h.request('GET', PATH, undefined, auth);
    assert.equal(res.status, 500);
    assert.equal((res.body as { error: { code: string } }).error.code, 'internal');
  }
  assert.equal(calls(h).length, 2);
}));

test('logs contain kit fields only, no content; cache hits add no counts', () => withDoor(async (h, auth) => {
  const brain = scene();
  brain.answers.push({ ...brain.answers[0]!, domainId: 'who' });
  h.setAgent({ [`GET /understanding/${USER}`]: () => ({ status: 200, body: brain }) });
  await h.request('GET', PATH, undefined, auth);
  await h.request('GET', PATH, undefined, auth);
  const lines = h.logLines.map((l) => JSON.parse(l)).filter((l) => l.door === 'you.understanding');
  assert.equal(lines[0].dropped, 1);
  assert.equal(lines[1].dropped, undefined);
  for (const line of lines) for (const key of Object.keys(line)) assert.ok((DOOR_LOG_FIELDS as readonly string[]).includes(key));
  for (const word of [...brain.answers.flatMap((a: Record<string, unknown>) => [a.answer, a.question, a.id]), 'what have you said you want?', 'what have you quit, and when?', 'who matters most, as distinct from most frequent?']) assert.equal(h.logLines.join('').includes(String(word)), false);
}));
