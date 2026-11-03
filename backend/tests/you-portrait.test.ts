/**
 * BE5.know acceptance: `GET /v2/you/portrait` over the brain's
 * `GET /portrait/:userId` (contract 05 §4; scopes/BE5.know.md). The brain is
 * the harness's fake agent; no store is involved.
 *
 *   (a) the v1 scene maps to fixtures/05/portrait.v1.json exactly
 *   (b) seven empty slots map to portrait.empty.json
 *   (c) the cache: one brain call per user per hour, forgetPortrait clears it
 *   (d) the brain is called with the token's user, never a client id
 *   (e) brain 500 and a hang are the envelope only, no brain words
 *   (f) the log line carries no text, excerpt or id
 *   (g) the door suite
 *   (h) ownership: another person's portrait is never answered, cached or not
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { doorSuite } from './support/door-suite.js';
import { startHarness, type AgentReply, type Harness } from './support/harness.js';
import { forgetPortrait } from '../src/you/portrait-cache.js';

const FIXTURES = join(__dirname, '..', '..', 'docs', 'team', 'contracts', 'fixtures', '05');
const fixture = (file: string) => JSON.parse(readFileSync(join(FIXTURES, file), 'utf8')) as { success: true; data: unknown };

const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const BUILT_AT = '2026-10-21T08:00:04.200Z';
const HOUR = 60 * 60 * 1000;

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

const emptySlot = (slot: string) => ({ slot, populated: false, items: [] });

/** The v1 scene as #153 shapes it: two goal facts, one tension pattern, one quoted self-talk line, four slots empty. */
function v1Scene() {
  return {
    builtAt: BUILT_AT,
    slots: {
      current_goals: {
        slot: 'current_goals',
        populated: true,
        items: [
          {
            kind: 'fact', id: id(502), text: 'run the half in march', at: '2026-10-18T07:12:00.000Z',
            sources: [{ kind: 'raw_content', id: id(601), contentType: 'journal_entry', at: '2026-10-18T07:12:00.000Z', excerpt: 'signed up for the half in march, twelve weeks out' }],
          },
          {
            kind: 'fact', id: id(503), text: 'sleep before midnight', at: '2026-10-15T22:40:00.000Z',
            sources: [{ kind: 'raw_content', id: id(602), contentType: 'journal_entry', at: '2026-10-15T22:40:00.000Z', excerpt: 'in bed by half eleven again, third night running' }],
          },
        ],
      },
      current_state: emptySlot('current_state'),
      live_tensions: {
        slot: 'live_tensions',
        populated: true,
        items: [{
          kind: 'pattern', id: id(201), text: 'late meetings push the run', at: '2026-10-20T18:05:00.000Z',
          sources: [
            { kind: 'raw_content', id: id(603), contentType: 'calendar', at: '2026-10-20T18:05:00.000Z', excerpt: 'planning review 17:30-19:00' },
            { kind: 'source_item', id: id(604), contentType: null, at: '2026-10-19T09:00:00.000Z', excerpt: null },
          ],
        }],
      },
      significant_people: emptySlot('significant_people'),
      open_threads: emptySlot('open_threads'),
      self_talk_now: {
        slot: 'self_talk_now',
        populated: true,
        items: [{ kind: 'fact', id: id(504), text: '"i\'m better when i plan sundays"', at: null, sources: [] }],
      },
      what_changed: emptySlot('what_changed'),
    },
    emptySlots: ['current_state', 'significant_people', 'open_threads', 'what_changed'],
  };
}

/** Words that appear only in the v1 scene: none of them may reach a log line or another person's answer. */
const SCENE_WORDS = ['half in march', 'midnight', 'twelve weeks', 'half eleven', 'late meetings', 'planning review', 'plan sundays', id(502), id(503), id(201), id(504), id(601), id(602), id(603), id(604)];

function emptyScene() {
  const slots = ['current_goals', 'current_state', 'live_tensions', 'significant_people', 'open_threads', 'self_talk_now', 'what_changed'];
  return { builtAt: BUILT_AT, slots: Object.fromEntries(slots.map((s) => [s, emptySlot(s)])), emptySlots: slots };
}

const v1Ok = (): AgentReply => ({ status: 200, body: v1Scene() });

/** Every agent timeout fires within half a second, so the door's 10 s never passes in a test. */
const quickTimer = (fire: () => void, ms: number) => {
  const t = setTimeout(fire, Math.min(ms, 500));
  return () => clearTimeout(t);
};

async function withDoor(fn: (h: Harness, auth: Record<string, string>) => Promise<void>, opts: { quickTimeouts?: boolean } = {}): Promise<void> {
  // The cache lives for the process: every test starts with nothing remembered for its users.
  forgetPortrait(USER);
  forgetPortrait(OTHER);
  const h = await startHarness({ agentRoutes: { [`GET /portrait/${USER}`]: v1Ok }, ...(opts.quickTimeouts ? { agentTimer: quickTimer } : {}) });
  try {
    await fn(h, { Authorization: `Bearer ${h.asUser(USER)}` });
  } finally {
    await h.close();
  }
}

const code = (body: unknown) => (body as { error?: { code?: string } }).error?.code;
const brainCalls = (h: Harness) => h.agentCalls.filter((c) => c.path.startsWith('/portrait/'));

// ── (g) the door suite ────────────────────────────────────────────────────────

doorSuite({
  method: 'GET', path: '/v2/you/portrait', bucket: 'read',
  invalid: { query: 'userId=22222222-2222-4222-8222-222222222222' },
  agent: { route: `GET /portrait/${USER}`, ok: v1Ok },
  expect: () => fixture('portrait.v1.json').data,
  // The door names no thing by id (the suite's skip branch is the right one); the cache is per process, so each test forgets first.
  setup: (_h, userId) => forgetPortrait(userId),
});

// ── The pass's tests ─────────────────────────────────────────────────────────

test('(a) the v1 scene is answered as fixtures/05/portrait.v1.json, line for line', () => withDoor(async (h, auth) => {
  const res = await h.request('GET', '/v2/you/portrait', undefined, auth);
  assert.equal(res.status, 200);
  assert.deepEqual(res.body, fixture('portrait.v1.json'));
  assert.equal(brainCalls(h).length, 1);
}));

test('(b) seven empty slots are answered as portrait.empty.json', () => withDoor(async (h, auth) => {
  h.setAgent({ [`GET /portrait/${USER}`]: () => ({ status: 200, body: emptyScene() }) });
  const res = await h.request('GET', '/v2/you/portrait', undefined, auth);
  assert.equal(res.status, 200);
  assert.deepEqual(res.body, fixture('portrait.empty.json'));
}));

test('(c) the portrait is cached per user for an hour, and forgetPortrait clears it', () => withDoor(async (h, auth) => {
  const first = await h.request('GET', '/v2/you/portrait', undefined, auth);
  const second = await h.request('GET', '/v2/you/portrait', undefined, auth);
  assert.equal(first.status, 200);
  assert.deepEqual(second.body, first.body, 'a hit answers the same body');
  assert.equal(brainCalls(h).length, 1, 'the same user twice is one brain call');

  h.clock.now += 59 * 60 * 1000;
  await h.request('GET', '/v2/you/portrait', undefined, auth);
  assert.equal(brainCalls(h).length, 1, 'still cached at 59 minutes');
  h.clock.now += 2 * 60 * 1000;
  await h.request('GET', '/v2/you/portrait', undefined, auth);
  assert.equal(brainCalls(h).length, 2, '61 minutes on, the brain is asked again');

  // A second user is a second brain call: the cache is per user, never shared.
  h.setAgent({ [`GET /portrait/${USER}`]: v1Ok, [`GET /portrait/${OTHER}`]: () => ({ status: 200, body: emptyScene() }) });
  const otherAuth = { Authorization: `Bearer ${h.asUser(OTHER)}` };
  const other = await h.request('GET', '/v2/you/portrait', undefined, otherAuth);
  assert.equal(other.status, 200);
  assert.equal(brainCalls(h).length, 3);
  assert.equal(brainCalls(h)[2]!.path, `/portrait/${OTHER}`);

  forgetPortrait(USER);
  await h.request('GET', '/v2/you/portrait', undefined, auth);
  assert.equal(brainCalls(h).length, 4, 'after forgetPortrait the brain is asked again');
  await h.request('GET', '/v2/you/portrait', undefined, otherAuth);
  assert.equal(brainCalls(h).length, 4, 'forgetting one user leaves the other cached');
}));

test('(c) the clock going past the hour serves a fresh portrait, not the stale one', () => withDoor(async (h, auth) => {
  await h.request('GET', '/v2/you/portrait', undefined, auth);
  h.setAgent({ [`GET /portrait/${USER}`]: () => ({ status: 200, body: emptyScene() }) });
  h.clock.now += HOUR + 1;
  const res = await h.request('GET', '/v2/you/portrait', undefined, auth);
  assert.deepEqual(res.body, fixture('portrait.empty.json'));
}));

test('(d) the brain is called with the token\'s user; a client userId or any query is invalid_request', () => withDoor(async (h, auth) => {
  await h.request('GET', '/v2/you/portrait', undefined, auth);
  assert.equal(brainCalls(h)[0]!.path, `/portrait/${USER}`);
  assert.equal(brainCalls(h)[0]!.method, 'GET');

  for (const query of [`userId=${OTHER}`, `user=${OTHER}`, 'fresh=1']) {
    const res = await h.request('GET', `/v2/you/portrait?${query}`, undefined, auth);
    assert.equal(res.status, 400, query);
    assert.equal(code(res.body), 'invalid_request');
  }
  assert.equal(brainCalls(h).length, 1, 'a refused request never reaches the brain');
}));

test('(e) a brain 500 is the envelope only, with none of the brain\'s words', () => withDoor(async (h, auth) => {
  h.setAgent({ [`GET /portrait/${USER}`]: () => ({ status: 500, body: { error: 'portrait read failed', detail: 'relation "assertions" does not exist' } }) });
  const res = await h.request('GET', '/v2/you/portrait', undefined, auth);
  assert.equal(res.status, 502);
  assert.equal(code(res.body), 'upstream_unavailable');
  assert.deepEqual(Object.keys(res.body as object).sort(), ['error', 'success']);
  assert.equal(JSON.stringify(res.body).includes('relation'), false);
  assert.equal(JSON.stringify(res.body).includes('portrait read failed'), false);
  assert.equal(JSON.stringify(h.logLines).includes('relation'), false, 'nor the log');
}));

test('(e) a brain that hangs is upstream_timeout', () => withDoor(async (h, auth) => {
  h.setAgent({ [`GET /portrait/${USER}`]: () => 'hang' });
  const res = await h.request('GET', '/v2/you/portrait', undefined, auth);
  assert.equal(res.status, 504);
  assert.equal(code(res.body), 'upstream_timeout');
}, { quickTimeouts: true }));

test('(e) a brain answer of the wrong shape is internal, never a half-mapped portrait', () => withDoor(async (h, auth) => {
  h.setAgent({ [`GET /portrait/${USER}`]: () => ({ status: 200, body: { builtAt: BUILT_AT, slots: 'nope' } }) });
  const res = await h.request('GET', '/v2/you/portrait', undefined, auth);
  assert.equal(res.status, 500);
  assert.equal(code(res.body), 'internal');
  const again = await h.request('GET', '/v2/you/portrait', undefined, auth);
  assert.equal(again.status, 500, 'nothing was cached from a failed read');
  assert.equal(brainCalls(h).length, 2);
}));

test('(f) the log line names counts only: no line text, excerpt or id', () => withDoor(async (h, auth) => {
  await h.request('GET', '/v2/you/portrait', undefined, auth);
  const line = JSON.parse(h.logLines.find((l) => l.includes('you.portrait'))!) as Record<string, unknown>;
  assert.equal(line.door, 'you.portrait');
  assert.equal(line.status, 200);
  assert.equal(line.userId, USER);
  for (const key of Object.keys(line)) assert.ok(['door', 'userId', 'status', 'ms', 'agentMs', 'dropped'].includes(key), `unexpected log field ${key}`);
  const text = JSON.stringify(h.logLines);
  for (const word of SCENE_WORDS) assert.equal(text.includes(word), false, `the log carries "${word.slice(0, 12)}"`);
}));

test('(h) ownership: a person gets their own portrait, never another person\'s, cached or not', () => withDoor(async (h, auth) => {
  h.setAgent({ [`GET /portrait/${USER}`]: v1Ok, [`GET /portrait/${OTHER}`]: () => ({ status: 200, body: emptyScene() }) });
  const mine = await h.request('GET', '/v2/you/portrait', undefined, auth);
  assert.deepEqual(mine.body, fixture('portrait.v1.json'));

  // The other person asks right after, while the first portrait is in the cache: the cache is keyed by the token's user.
  const otherAuth = { Authorization: `Bearer ${h.asUser(OTHER)}` };
  const theirs = await h.request('GET', '/v2/you/portrait', undefined, otherAuth);
  assert.equal(theirs.status, 200);
  assert.deepEqual(theirs.body, fixture('portrait.empty.json'));
  const text = JSON.stringify(theirs.body);
  for (const word of SCENE_WORDS) assert.equal(text.includes(word), false, `another person's answer carries "${word.slice(0, 12)}"`);
  assert.deepEqual(brainCalls(h).map((c) => c.path), [`/portrait/${USER}`, `/portrait/${OTHER}`], 'each person is read under their own id');

  // And asking as the other person for the first person's id is a strict-schema refusal, not a lookup.
  const probe = await h.request('GET', `/v2/you/portrait?userId=${USER}`, undefined, otherAuth);
  assert.equal(probe.status, 400);
  assert.equal(brainCalls(h).length, 2);
}));
