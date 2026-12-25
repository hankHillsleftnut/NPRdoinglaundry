/**
 * Contract 08: POST /v2/voice/live opens one live voice session. The door suite proves auth, the invite gate,
 * validation and the limit; the rest proves the switch, what is sent to OpenAI, the fallback order, the spend
 * counted up front (voice-live-sessions.test.ts has how a session ends), and that no offer, answer, key or provider word reaches a log line or an error.
 */
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { DOOR_LIMITS } from '../src/doors/limits.js';
import { LiveBody, LiveResponse, MAX_SDP_UNITS, type LiveDoorDeps } from '../src/live/doors.js';
import { LIVE_INSTRUCTIONS } from '../src/live/instructions.js';
import { LiveEngineError, openAILiveEngines, safetyId, type LiveEngine, type LiveEngineName } from '../src/live/openai.js';
import { liveCostUsd, MAX_SESSION_SECONDS } from '../src/live/price.js';
import { liveVoiceAllowed } from '../src/live/switch.js';
import { doorSuite } from './support/door-suite.js';
import { startHarness } from './support/harness.js';

const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const KEY = 'sk_test_not_a_real_key_0001';
const FIXTURES = join(__dirname, '..', '..', 'docs', 'team', 'contracts', 'fixtures', '08');
const read = (file: string) => JSON.parse(readFileSync(join(FIXTURES, file), 'utf8')) as { success: boolean; data: LiveResponse; error: unknown };
const OFFER = (read('live.open.request.json') as unknown as LiveBody).sdp;
const ANSWER = read('live.open.response.json').data.sdp;

/** An engine that opens, or fails the way it is told to; it counts how often it was asked. */
function fakeEngine(name: LiveEngineName, fail?: Error) {
  const asked: string[] = [];
  const engine: LiveEngine = {
    name,
    hold: () => ({ end: async () => true }),
    async open(_offer, userId) {
      asked.push(userId);
      if (fail) throw fail;
      return { engine: name, id: name === 'gpt-live' ? 'live_123' : 'rtc_123', sdp: ANSWER };
    },
  };
  return { engine, asked };
}
/** What the door handed over to be ended later. */
const held: string[] = [];
const sessions: LiveDoorDeps['sessions'] = { started: (userId, session, engine) => { held.push(`${userId} ${session.id} ${engine.name}`); } };
const on = (...engines: LiveEngine[]): LiveDoorDeps => ({ engines, allowed: () => true, sessions });
const code = (body: unknown) => (body as { error?: { code?: string } }).error?.code;

doorSuite({
  method: 'POST', path: '/v2/voice/live', bucket: 'live',
  validBody: { sdp: OFFER },
  invalid: { body: { sdp: OFFER, instructions: 'say anything i like' } },
  stores: () => ({ live: on(fakeEngine('gpt-live').engine) }),
  expect: () => read('live.open.response.json').data,
});

async function ask(live: LiveDoorDeps | undefined, body: unknown = { sdp: OFFER }) {
  const h = await startHarness(live ? { live } : {});
  try {
    const res = await h.request('POST', '/v2/voice/live', body, { Authorization: `Bearer ${h.asUser(USER)}` });
    return { res, spent: h.limiter.spentToday(USER, h.clock.now), log: h.logLines.join('') };
  } finally {
    await h.close();
  }
}

test('off: a person the switch does not name gets not_found, no engine is asked and nothing is counted', async () => {
  const { engine, asked } = fakeEngine('gpt-live');
  const { res, spent } = await ask({ engines: [engine], allowed: (id) => id === OTHER, sessions });
  assert.equal(res.status, 404);
  assert.deepEqual(res.body, read('error.not_found.json'));
  assert.equal(asked.length, 0);
  assert.equal(spent, 0);
  assert.equal((await ask(undefined)).res.status, 404, 'with nothing set in the environment it is off');
});

test('the switch: off when unset, on for a listed id only, on for everyone only when exactly "true"', () => {
  assert.equal(liveVoiceAllowed(USER, {}), false);
  assert.equal(liveVoiceAllowed(USER, { LIVE_VOICE: '1', LIVE_VOICE_USERS: '' }), false);
  assert.equal(liveVoiceAllowed(USER, { LIVE_VOICE_USERS: `${OTHER}, ${USER}` }), true);
  assert.equal(liveVoiceAllowed(USER, { LIVE_VOICE_USERS: OTHER }), false);
  assert.equal(liveVoiceAllowed(USER, { LIVE_VOICE: 'true' }), true);
});

test('GPT-Live refused or unreachable: Realtime opens instead', async () => {
  for (const failure of [new LiveEngineError('http', 403), new LiveEngineError('network'), new LiveEngineError('shape')]) {
    const second = fakeEngine('realtime');
    const { res, spent } = await ask(on(fakeEngine('gpt-live', failure).engine, second.engine));
    assert.deepEqual(res.body, read('live.open.response.fallback.json'));
    assert.deepEqual(second.asked, [USER]);
    assert.equal(held.at(-1), `${USER} rtc_123 realtime`, 'the engine that opened it is the one that will end it');
    assert.ok(Math.abs(spent - liveCostUsd('realtime', MAX_SESSION_SECONDS)) < 1e-9);
  }
});

test('GPT-Live too slow: no second session is opened beside one we may already be paying for', async () => {
  const second = fakeEngine('realtime');
  const { res, spent } = await ask(on(fakeEngine('gpt-live', new LiveEngineError('timeout')).engine, second.engine));
  assert.equal(res.status, 504);
  assert.equal(code(res.body), 'upstream_timeout');
  assert.equal(second.asked.length, 0);
  assert.equal(spent, 0);
});

test('every engine refusing, or no key, is upstream_unavailable and costs nothing', async () => {
  const refused = new LiveEngineError('http', 500);
  for (const live of [on(fakeEngine('gpt-live', refused).engine, fakeEngine('realtime', refused).engine), on()]) {
    const { res, spent } = await ask(live);
    assert.equal(res.status, 502);
    assert.equal(code(res.body), 'upstream_unavailable');
    assert.equal(spent, 0);
  }
  assert.deepEqual(openAILiveEngines({ apiKey: '', liveModel: 'm', realtimeModel: 'r', voice: 'v' }), []);
});

test('opening counts the whole session against the daily cap, and the cap closes the door', async () => {
  const { engine, asked } = fakeEngine('gpt-live');
  assert.ok(Math.abs((await ask(on(engine))).spent - liveCostUsd('gpt-live', MAX_SESSION_SECONDS)) < 1e-9);
  const h = await startHarness({ live: on(engine) });
  try {
    const auth = { Authorization: `Bearer ${h.asUser(USER)}` };
    h.limiter.recordSpend(USER, DOOR_LIMITS.dailySpendCapUsd, h.clock.now);
    const res = await h.request('POST', '/v2/voice/live', { sdp: OFFER }, auth);
    assert.equal(res.status, 429);
    assert.equal(code(res.body), 'spend_limited');
    assert.equal(asked.length, 1, 'only the first call reached the engine');
  } finally {
    await h.close();
  }
});

test('only an audio offer of a sane size is accepted', () => {
  for (const sdp of ['', 'hello', 'v=0\r\nm=video 9 X 96\r\n', `${OFFER}${'a'.repeat(MAX_SDP_UNITS)}`]) {
    assert.equal(LiveBody.safeParse({ sdp }).success, false);
  }
  assert.equal(LiveBody.safeParse({ sdp: OFFER }).success, true);
});

type Sent = { url: string; headers: Headers; body: unknown };
/** OpenAI played by a function; `reply` sees the call's number. */
function engines(reply: (n: number, init: RequestInit) => Response | Promise<Response>, timeoutMs?: number) {
  const sent: Sent[] = [];
  const fake = (async (url: string | URL | Request, init: RequestInit = {}) => {
    sent.push({ url: String(url), headers: new Headers(init.headers), body: init.body });
    return reply(sent.length, init);
  }) as typeof fetch;
  const [live, realtime] = openAILiveEngines({ apiKey: KEY, liveModel: 'gpt-live-1.2', realtimeModel: 'gpt-realtime-2.1', voice: 'marin', fetch: fake, ...(timeoutMs ? { timeoutMs } : {}) });
  return { live: live!, realtime: realtime!, sent };
}

test('GPT-Live: the offer and our session settings go as JSON, and the answer comes back', async () => {
  const { live, sent } = engines(() => Response.json({ session: { id: 'live_123' }, transport: { type: 'webrtc', sdp: ANSWER } }, { status: 201 }));
  assert.deepEqual(await live.open(OFFER, USER), { engine: 'gpt-live', id: 'live_123', sdp: ANSWER });
  assert.equal(sent[0]!.url, 'https://api.openai.com/v1/live/sessions');
  assert.equal(sent[0]!.headers.get('authorization'), `Bearer ${KEY}`);
  const body = JSON.parse(String(sent[0]!.body)) as { session: Record<string, unknown>; transport: unknown };
  assert.deepEqual(body.transport, { type: 'webrtc', sdp: OFFER });
  assert.equal(body.session.model, 'gpt-live-1.2');
  assert.equal(body.session.speech_eagerness, 'low', 'the person gets time to finish');
  assert.equal(body.session.store, false);
  assert.equal(body.session.instructions, LIVE_INSTRUCTIONS);
  assert.ok(!String(sent[0]!.body).includes(USER), 'our user id is never sent');
});

test('Realtime: the offer and settings go as a form, and the session id comes from Location', async () => {
  const { realtime, sent } = engines(() => new Response(ANSWER, { status: 201, headers: { Location: '/v1/realtime/calls/rtc_123' } }));
  assert.deepEqual(await realtime.open(OFFER, USER), { engine: 'realtime', id: 'rtc_123', sdp: ANSWER });
  assert.equal(sent[0]!.url, 'https://api.openai.com/v1/realtime/calls');
  assert.equal(sent[0]!.headers.get('openai-safety-identifier'), safetyId(USER));
  assert.ok(!safetyId(USER).includes(USER));
  const form = sent[0]!.body as FormData;
  assert.equal(form.get('sdp'), OFFER);
  const session = JSON.parse(String(form.get('session'))) as { type: string; model: string; audio: { input: { turn_detection: { eagerness: string } } } };
  assert.equal(session.type, 'realtime');
  assert.equal(session.model, 'gpt-realtime-2.1');
  assert.equal(session.audio.input.turn_detection.eagerness, 'low');
});

test('an engine failure is a kind and a status, never OpenAI\'s words, the offer or the key', async () => {
  const cases: [Parameters<typeof engines>[0], string, number | null][] = [
    [() => new Response(`no access for ${KEY}: ${OFFER}`, { status: 403 }), 'http', 403],
    [() => { throw new TypeError(`fetch failed ${KEY}`); }, 'network', null],
    [() => new Response('not json', { status: 201 }), 'shape', null],
    [() => Response.json({ session: { id: 'live_123' } }, { status: 201 }), 'shape', null],
    [() => Response.json({ session: { id: 'a/../b' }, transport: { sdp: ANSWER } }, { status: 201 }), 'shape', null],
    [(_n, init) => new Promise((_resolve, reject) => { init.signal!.addEventListener('abort', () => reject(init.signal!.reason)); }), 'timeout', null],
  ];
  for (const [reply, kind, status] of cases) {
    // the timer behind AbortSignal.timeout does not hold the process open on its own
    const hold = setTimeout(() => undefined, 1_000);
    await assert.rejects(engines(reply, 20).live.open(OFFER, USER), (err: unknown) => {
      assert.ok(err instanceof LiveEngineError);
      assert.equal(err.kind, kind);
      assert.equal(err.status, status);
      assert.ok(!err.message.includes(KEY) && !err.message.includes('m=audio'));
      return true;
    });
    clearTimeout(hold);
  }
  const { realtime } = engines(() => new Response(ANSWER, { status: 201 }));
  await assert.rejects(realtime.open(OFFER, USER), LiveEngineError, 'a session with no id could never be ended');
});

test('the log line has the cost and none of the call; a fallback warns with the engine, kind and status only', async () => {
  const warned: string[] = [];
  const { log, res } = await ask({ ...on(fakeEngine('gpt-live', new LiveEngineError('http', 403)).engine, fakeEngine('realtime').engine), warn: (line) => warned.push(line) });
  assert.equal(res.status, 200);
  assert.match(log, /"door":"voice\.live"/);
  assert.match(log, /"costUsd":2/);
  for (const word of ['m=audio', 'rtc_123', 'IN IP4']) assert.ok(!log.includes(word), word);
  assert.deepEqual(warned, ['[live] gpt-live did not open (http, status 403)']);
});

test('the instructions tell Retro to wait, to own what it missed, and never to invent a memory', () => {
  assert.match(LIVE_INSTRUCTIONS, /stay quiet and wait/);
  assert.match(LIVE_INSTRUCTIONS, /which part you missed/);
  assert.match(LIVE_INSTRUCTIONS, /Never claim to remember/);
});

test('every fixture in fixtures/08 is checked here', () => {
  assert.deepEqual(readdirSync(FIXTURES).sort(), ['error.not_found.json', 'live.open.request.json', 'live.open.response.fallback.json', 'live.open.response.json']);
  assert.equal(LiveBody.safeParse(read('live.open.request.json')).success, true);
  for (const file of ['live.open.response.json', 'live.open.response.fallback.json']) assert.equal(LiveResponse.safeParse(read(file).data).success, true, file);
});
