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
 *   (i) a correction by the person drops their cached portrait, nobody else's
 *   (j) a forget that lands during the brain read is not undone by that read's answer
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { doorSuite } from './support/door-suite.js';
import { startHarness, type AgentReply, type Harness } from './support/harness.js';
import { forgetPortrait, PortraitCache, portraitCache } from '../src/you/portrait-cache.js';
import type { Portrait } from '../src/you/portrait-map.js';
import type { ClaimRef, CorrectionStore } from '../src/corrections/store.js';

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

/** The fixtures' claim (contract 02): one live fact per person, so the corrections doors have something to retire. */
const FACT = '00000000-0000-4000-8000-000000000305';
const OTHERS_FACT = '00000000-0000-4000-8000-000000000399';
function memoryCorrectionStore(): CorrectionStore {
  const rows = [
    { userId: USER, kind: 'fact' as const, id: FACT, text: "you're training for a half marathon" },
    { userId: OTHER, kind: 'fact' as const, id: OTHERS_FACT, text: 'you take the train to work' },
  ];
  return {
    async claim(userId: string, ref: ClaimRef) {
      const row = rows.find((r) => r.userId === userId && r.kind === ref.kind && r.id === ref.id);
      return row ? { text: row.text, live: true, rejected: false } : null;
    },
  };
}

async function withDoor(fn: (h: Harness, auth: Record<string, string>) => Promise<void>, opts: { quickTimeouts?: boolean } = {}): Promise<void> {
  // The cache lives for the process: every test starts with nothing remembered for its users.
  forgetPortrait(USER);
  forgetPortrait(OTHER);
  const h = await startHarness({ agentRoutes: { [`GET /portrait/${USER}`]: v1Ok }, corrections: memoryCorrectionStore(), ...(opts.quickTimeouts ? { agentTimer: quickTimer } : {}) });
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

// ── (i) a correction drops the person's cached portrait ──────────────────────

test('(i) a correction the brain applies drops the caller\'s cached portrait: the next read asks the brain again', () => withDoor(async (h, auth) => {
  h.setAgent({
    [`GET /portrait/${USER}`]: v1Ok,
    [`GET /portrait/${OTHER}`]: () => ({ status: 200, body: emptyScene() }),
    'POST /corrections': () => ({ status: 200, body: { outcome: 'applied', target: { kind: 'fact', id: FACT, text: "you're training for a half marathon" }, retired: 1, echo: 'Got it.' } }),
    'POST /corrections/confirm': () => ({ status: 200, body: { outcome: 'applied', retired: 1 } }),
  });
  const otherAuth = { Authorization: `Bearer ${h.asUser(OTHER)}` };
  await h.request('GET', '/v2/you/portrait', undefined, auth);
  await h.request('GET', '/v2/you/portrait', undefined, otherAuth);
  assert.equal(brainCalls(h).length, 2, 'both portraits warm');

  // "not right", in words: the brain applies it.
  const created = await h.request('POST', '/v2/corrections', { text: 'i am not training for a half' }, auth);
  assert.equal(created.status, 200, JSON.stringify(created.body));
  await h.request('GET', '/v2/you/portrait', undefined, auth);
  assert.equal(brainCalls(h).length, 3, 'after an applied correction the brain is asked again');
  await h.request('GET', '/v2/you/portrait', undefined, auth);
  assert.equal(brainCalls(h).length, 3, 'and the fresh answer is cached');

  // Confirm on a picked claim: the same.
  const confirmed = await h.request('POST', '/v2/corrections/confirm', { kind: 'fact', id: FACT, mode: 'wrong' }, auth);
  assert.equal(confirmed.status, 200, JSON.stringify(confirmed.body));
  await h.request('GET', '/v2/you/portrait', undefined, auth);
  assert.equal(brainCalls(h).length, 4, 'after a confirmed correction the brain is asked again');

  // The other person's portrait was never touched by this person's corrections.
  await h.request('GET', '/v2/you/portrait', undefined, otherAuth);
  assert.equal(brainCalls(h).length, 4, 'another person\'s cache is not dropped by my correction');
  assert.deepEqual(brainCalls(h).map((c) => c.path), [`/portrait/${USER}`, `/portrait/${OTHER}`, `/portrait/${USER}`, `/portrait/${USER}`]);
}));

test('(i) a correction the brain does not apply (confirm, not a correction) keeps the cache', () => withDoor(async (h, auth) => {
  await h.request('GET', '/v2/you/portrait', undefined, auth);
  for (const reply of [{ outcome: 'not_a_correction' }, { outcome: 'confirm', candidates: [{ kind: 'fact', id: FACT, text: 'x' }] }]) {
    h.setAgent({ [`GET /portrait/${USER}`]: v1Ok, 'POST /corrections': () => ({ status: 200, body: reply }) });
    const res = await h.request('POST', '/v2/corrections', { text: 'hmm' }, auth);
    assert.equal(res.status, 200);
  }
  // `about` names the claim: no brain call, nothing applied, nothing to forget.
  const about = await h.request('POST', '/v2/corrections', { text: 'not right', about: { kind: 'fact', id: FACT } }, auth);
  assert.equal(about.status, 200);
  await h.request('GET', '/v2/you/portrait', undefined, auth);
  assert.equal(brainCalls(h).length, 1, 'nothing applied, so the portrait stays cached');
}));

// ── (j) a forget during the brain read wins over that read's answer ──────────

test('(j) a forgetPortrait that lands while the brain read is in flight is not undone when the read completes', () => withDoor(async (h, auth) => {
  let release!: (reply: AgentReply) => void;
  const held = new Promise<AgentReply>((resolve) => { release = resolve; });
  let calls = 0;
  h.setAgent({ [`GET /portrait/${USER}`]: () => (++calls === 1 ? held : { status: 200, body: emptyScene() }) });

  const inFlight = h.request('GET', '/v2/you/portrait', undefined, auth);
  // Wait until the door has reached the brain, then the correction lands (the corrections doors call forgetPortrait).
  for (let i = 0; i < 400 && brainCalls(h).length < 1; i++) await new Promise((r) => setTimeout(r, 5));
  assert.equal(brainCalls(h).length, 1, 'the door reached the brain within 2 s');
  forgetPortrait(USER);
  release(v1Ok());
  const first = await inFlight;
  assert.equal(first.status, 200);
  assert.deepEqual(first.body, fixture('portrait.v1.json'), 'the in-flight read still answers what the brain gave it');

  const next = await h.request('GET', '/v2/you/portrait', undefined, auth);
  assert.equal(brainCalls(h).length, 2, 'the pre-forget answer was not cached: the brain is asked again');
  assert.deepEqual(next.body, fixture('portrait.empty.json'), 'and the post-change portrait is what the person sees');
  await h.request('GET', '/v2/you/portrait', undefined, auth);
  assert.equal(brainCalls(h).length, 2, 'which is then cached as usual');
  assert.equal(portraitCache.tracked, 0, 'every ticket was released: nothing is held for the user');
}));

test('(j) a brain error still releases the ticket', () => withDoor(async (h, auth) => {
  h.setAgent({ [`GET /portrait/${USER}`]: () => ({ status: 500, body: { error: 'x' } }) });
  const res = await h.request('GET', '/v2/you/portrait', undefined, auth);
  assert.equal(res.status, 502);
  assert.equal(portraitCache.tracked, 0);
}));

test('(j) the cache itself: a ticket older than the user\'s generation makes set a no-op; other users and later tickets are unaffected', () => {
  const cache = new PortraitCache();
  const portrait: Portrait = { builtAt: BUILT_AT, sections: [], empty: [] };
  const ticket = cache.ticket(USER);
  cache.forget(USER);
  cache.set(USER, portrait, 0, ticket);
  assert.equal(cache.get(USER, 1), undefined, 'a set with a stale ticket keeps nothing');
  cache.set(USER, portrait, 0, cache.ticket(USER));
  assert.deepEqual(cache.get(USER, 1), portrait, 'a fresh ticket sets');
  const otherTicket = cache.ticket(OTHER);
  cache.forget(USER);
  cache.set(OTHER, portrait, 0, otherTicket);
  assert.deepEqual(cache.get(OTHER, 1), portrait, 'forgetting one user does not stale another\'s ticket');
  assert.equal(cache.get(USER, 1), undefined);
  cache.set(USER, portrait, 0);
  assert.deepEqual(cache.get(USER, 1), portrait, 'no ticket means the ticket of now');
});

test('(j) pruning an entry never revives a stale ticket: forget, re-cache, prune, then the pre-forget answer lands', () => {
  const cache = new PortraitCache(60 * 60 * 1000, 2);
  const p = { builtAt: 'x', sections: [], empty: [] } as unknown as Portrait;
  const t0 = cache.ticket('A');
  cache.forget('A');
  const t1 = cache.ticket('A');
  cache.set('A', p, 1, t1);
  cache.set('B', p, 2);
  cache.set('C', p, 3); // A is pruned
  cache.set('A', p, 4, t0); // R1's pre-forget answer
  assert.equal(cache.get('A', 5), undefined);
  cache.set('A', p, 6, cache.ticket('A')); // a fresh ticket still works
  assert.ok(cache.get('A', 7));
});

test('(j) pruning then a second forget: the ticket from before the second forget is still refused', () => {
  const cache = new PortraitCache(60 * 60 * 1000, 2);
  const p = { builtAt: 'x', sections: [], empty: [] } as unknown as Portrait;
  cache.forget('A');
  const t = cache.ticket('A');
  cache.set('A', p, 1, t);
  cache.set('B', p, 2);
  cache.set('C', p, 3); // A is pruned
  cache.forget('A');
  cache.set('A', p, 4, t);
  assert.equal(cache.get('A', 5), undefined);
  cache.forget('B'); // another user's forget does not block A
  cache.set('A', p, 6, cache.ticket('A'));
  assert.ok(cache.get('A', 7));
});

test('(j) generations are bounded: a forget with no read in flight keeps nothing, and the last release drops the user', () => {
  const cache = new PortraitCache();
  for (let i = 0; i < 1000; i++) cache.forget(`user-${i}`);
  assert.equal(cache.tracked, 0, 'a thousand people correcting with nothing in flight hold no state');
  cache.ticket('A');
  cache.forget('A');
  assert.equal(cache.tracked, 1);
  cache.release('A');
  assert.equal(cache.tracked, 0, 'the last read for A ended: its generation is gone');
});

test('(j) dropping a generation never revives a stale ticket: overlapping reads, the newer ends first', () => {
  const cache = new PortraitCache();
  const p = { builtAt: 'x', sections: [], empty: [] } as unknown as Portrait;
  const old = cache.ticket('A'); // R1 starts
  cache.forget('A'); // a correction lands during R1
  const fresh = cache.ticket('A'); // R2 starts after it
  cache.set('A', p, 1, fresh);
  cache.release('A'); // R2 ends first: R1 still holds a ticket, so the generation stays
  assert.equal(cache.tracked, 1);
  cache.forget('A'); // a second correction, R1 still in flight
  cache.set('A', p, 2, old); // R1's pre-correction answer lands
  assert.equal(cache.get('A', 3), undefined, 'the stale answer is refused');
  cache.release('A');
  assert.equal(cache.tracked, 0);
  const t = cache.ticket('A'); // after everything ended, a new read caches as usual
  cache.set('A', p, 4, t);
  cache.release('A');
  assert.ok(cache.get('A', 5));
});
