/**
 * F338: POST /v2/voice/speak, Retro's real voice for short lines (never the phone's own). The door suite proves
 * auth, the invite gate, validation and the limit; the rest proves the batch, the fixed-line cache, per-line
 * failure, the spend estimate, "not configured", and that no word, key or voice id reaches a log line or an answer.
 */
import assert from 'node:assert/strict';
import test from 'node:test';
import { doorSuite } from './support/door-suite.js';
import { startHarness } from './support/harness.js';
import { SpeechProviderError } from '../src/services/speech-synth.js';
import { DOOR_LIMITS } from '../src/doors/limits.js';
import { DONT_KNOW_REFLECTION, NEUTRAL_REFLECTIONS } from '../src/onboarding/reflect.js';
import { LINE_TIMEOUT_MS, MAX_LINES, MAX_LINE_UNITS, MemoryLineCache, VOICE_USD_PER_1K_CHARS, elevenLabsLineVoice, lineKey, speakLines, type LineVoice } from '../src/voice/lines.js';
import { SpeakResponse } from '../src/voice/doors.js';

const USER = '11111111-1111-4111-8111-111111111111';
const KEY = 'sk_test_not_a_real_key_0001';
const VOICE_ID = 'voice_test_not_real_0001';

/** A voice whose audio is "mp3:" + the text, so order is checkable; `fail` names lines that fail. */
function fakeVoice(fail: (text: string) => boolean = () => false) {
  const said: string[] = [];
  const voice: LineVoice = {
    tag: 'test-voice',
    async say(text) {
      said.push(text);
      if (fail(text)) throw new SpeechProviderError('http', 401, `bad key; text was: ${text}`);
      return Buffer.from(`mp3:${text}`);
    },
  };
  return { voice, said };
}
const b64 = (text: string) => Buffer.from(`mp3:${text}`).toString('base64');

doorSuite({
  method: 'POST', path: '/v2/voice/speak', bucket: 'voice',
  validBody: { lines: ['first, where are you based?'], fixed: true },
  invalid: { body: { lines: ['hello'], userId: USER } },
  stores: () => ({ lineVoice: fakeVoice().voice }),
  expect: () => ({ format: 'mp3', clips: [{ audio: b64('first, where are you based?') }] }),
});

test('a batch: one clip per line in order; a fixed line is made once and then served from memory', async () => {
  const { voice, said } = fakeVoice();
  const cache = new MemoryLineCache();
  const lines = ['first, where are you based?', 'take your time.', 'first, where are you based?'];
  const first = await speakLines(lines, true, { voice, cache });
  assert.deepEqual(first.clips.map((c) => c?.toString()), lines.map((l) => `mp3:${l}`));
  assert.deepEqual([...said].sort(), ['first, where are you based?', 'take your time.'], 'a repeated line is made once');
  assert.equal(first.synthChars, 'first, where are you based?'.length + 'take your time.'.length);
  const again = await speakLines(lines, true, { voice, cache });
  assert.equal(said.length, 2, 'nothing made again');
  assert.equal(again.synthChars, 0, 'and nothing spent');
  assert.deepEqual(again.clips.map((c) => c?.toString()), lines.map((l) => `mp3:${l}`));
});

test('a reflection (not fixed) is never kept', async () => {
  const { voice, said } = fakeVoice();
  const cache = new MemoryLineCache();
  await speakLines(['the bay area. noted.'], false, { voice, cache });
  await speakLines(['the bay area. noted.'], false, { voice, cache });
  assert.equal(said.length, 2);
  assert.equal(cache.size, 0);
});

test('M3: the server\'s stock reflections are kept whoever asks, and the voice door has its own bucket with the spend cap', async () => {
  const { voice, said } = fakeVoice();
  const h = await startHarness({ lineVoice: voice });
  try {
    const auth = { Authorization: `Bearer ${h.asUser(USER)}` };
    for (const line of [...NEUTRAL_REFLECTIONS, DONT_KNOW_REFLECTION]) {
      for (let i = 0; i < 2; i++) assert.equal((await h.request('POST', '/v2/voice/speak', { lines: [line] }, auth)).status, 200);
    }
    assert.equal(said.length, NEUTRAL_REFLECTIONS.length + 1, 'each stock line is synthesized once, with no fixed flag from the app');
    // a whole onboarding and more in one minute: 2 prefetches + a line per reflection, repeat, skip and nudge
    const used = 2 * (NEUTRAL_REFLECTIONS.length + 1);
    for (let i = used; i < DOOR_LIMITS.buckets.voice[0]!.max; i++) assert.equal((await h.request('POST', '/v2/voice/speak', { lines: [`line ${i}`] }, auth)).status, 200);
    assert.ok(DOOR_LIMITS.buckets.voice[0]!.max >= 24, 'room for one onboarding twice over');
    // the voice never used the expensive doors' ten a minute
    for (let i = 0; i < DOOR_LIMITS.buckets.expensive[0]!.max; i++) assert.equal(h.limiter.take(USER, 'expensive', h.clock.now).ok, true);
    const over = await h.request('POST', '/v2/voice/speak', { lines: ['one more'] }, auth);
    assert.equal(over.status, 429);
    assert.equal((over.body as { error: { code: string } }).error.code, 'rate_limited');
    // the spend cap binds on this bucket too
    const capped = '22222222-2222-4222-8222-222222222222';
    h.users.set(capped, { ...h.users.get(USER)!, id: capped });
    h.limiter.recordSpend(capped, DOOR_LIMITS.dailySpendCapUsd, h.clock.now);
    const spent = await h.request('POST', '/v2/voice/speak', { lines: ['hello'] }, { Authorization: `Bearer ${h.asUser(capped)}` });
    assert.equal(spent.status, 429);
    assert.equal((spent.body as { error: { code: string } }).error.code, 'spend_limited');
  } finally {
    await h.close();
  }
});

test('the provider is given less time than the app waits (L3)', () => {
  assert.ok(LINE_TIMEOUT_MS < 4_000, 'VoiceTiming.voiceFetchTimeout is 4 s');
});

test('one line failing leaves the others; the failure is counted and named without its words', async () => {
  const { voice } = fakeVoice((text) => text.includes('time'));
  const r = await speakLines(['got it. thank you.', 'take your time.'], true, { voice, cache: new MemoryLineCache() });
  assert.equal(r.clips[0]?.toString(), 'mp3:got it. thank you.');
  assert.equal(r.clips[1], null);
  assert.equal(r.failures, 1);
  assert.equal(r.firstFailure, 'http, status 401');
});

test('the memory cache is bounded by count and bytes, oldest out first', () => {
  const cache = new MemoryLineCache(2, 10);
  cache.set('a', Buffer.alloc(4));
  cache.set('b', Buffer.alloc(4));
  assert.ok(cache.get('a'));
  cache.set('c', Buffer.alloc(4));
  assert.equal(cache.get('b'), undefined, 'b was the least recently used');
  assert.ok(cache.get('a') && cache.get('c'));
  cache.set('huge', Buffer.alloc(11));
  assert.equal(cache.get('huge'), undefined);
  assert.notEqual(lineKey('v1', 'x'), lineKey('v2', 'x'), 'another voice is another clip');
});

test('the ElevenLabs voice: key and voice from config only, the fast model, one provider call per line; no key or no voice id is no voice', async () => {
  assert.equal(elevenLabsLineVoice({ apiKey: '', voiceId: VOICE_ID, model: 'm' }), null);
  assert.equal(elevenLabsLineVoice({ apiKey: KEY, voiceId: '', model: 'm' }), null);
  const calls: { url: string; key: string | null; body: { text: string; model_id: string } }[] = [];
  const fake = (async (url: string | URL | Request, init?: RequestInit) => {
    calls.push({ url: String(url), key: new Headers(init?.headers).get('xi-api-key'), body: JSON.parse(String(init?.body)) });
    return new Response('audio-bytes', { status: 200 });
  }) as typeof fetch;
  const voice = elevenLabsLineVoice({ apiKey: KEY, voiceId: VOICE_ID, model: 'eleven_flash_v2_5', fetch: fake })!;
  assert.equal((await voice.say('take your time.')).toString(), 'audio-bytes');
  assert.equal(calls.length, 1);
  assert.ok(calls[0]!.url.endsWith(`/v1/text-to-speech/${VOICE_ID}`));
  assert.equal(calls[0]!.key, KEY);
  assert.deepEqual(calls[0]!.body.text, 'take your time.');
  assert.equal(calls[0]!.body.model_id, 'eleven_flash_v2_5');
  assert.ok(!voice.tag.includes(VOICE_ID) && !voice.tag.includes(KEY), 'the cache tag reveals neither');
});

test('the door: clips as base64, partial failure as null, cost estimated and logged; nothing said, no key and no voice id in the log or the answer', async () => {
  const provider = (async (_url: string | URL | Request, init?: RequestInit) => {
    const text = (JSON.parse(String(init?.body)) as { text: string }).text;
    return text.includes('fail') ? new Response(`quota; text was: ${text}`, { status: 429 }) : new Response(`mp3:${text}`, { status: 200 });
  }) as typeof fetch;
  const h = await startHarness({ lineVoice: elevenLabsLineVoice({ apiKey: KEY, voiceId: VOICE_ID, model: 'eleven_flash_v2_5', fetch: provider }) });
  const warned: string[] = [];
  const realWarn = console.warn;
  console.warn = (line: string) => { warned.push(String(line)); };
  try {
    const auth = { Authorization: `Bearer ${h.asUser(USER)}` };
    const lines = ['what do you care about most?', 'this one will fail'];
    const res = await h.request('POST', '/v2/voice/speak', { lines }, auth);
    assert.equal(res.status, 200);
    const data = SpeakResponse.parse((res.body as { data: unknown }).data);
    assert.deepEqual(data, { format: 'mp3', clips: [{ audio: b64(lines[0]!) }, { audio: null }] });

    const everything = [h.logLines.join('\n'), warned.join('\n'), JSON.stringify(res.body)].join('\n');
    for (const secret of [KEY, VOICE_ID, 'care about', 'will fail', 'quota']) assert.ok(!everything.includes(secret), secret);
    assert.ok(warned.some((w) => w.includes('1 of 2 lines failed (http, status 429)')));
    const line = h.logLines.map((l) => JSON.parse(l) as Record<string, unknown>).find((l) => l.door === 'voice.speak')!;
    assert.equal(line.events, 2);
    assert.equal(line.failures, 1);
    const expected = ((lines[0]!.length + lines[1]!.length) * VOICE_USD_PER_1K_CHARS) / 1000;
    assert.ok(Math.abs((line.costUsd as number) - expected) < 1e-9);
    assert.ok(Math.abs(h.limiter.spentToday(USER, h.clock.now) - expected) < 1e-9, 'counted against the daily cap');

    const allFail = await h.request('POST', '/v2/voice/speak', { lines: ['fail', 'fail too'] }, auth);
    assert.equal(allFail.status, 502);
    assert.equal((allFail.body as { error: { code: string } }).error.code, 'upstream_unavailable');
  } finally {
    console.warn = realWarn;
    await h.close();
  }
});

test('the door: no voice configured is upstream_unavailable (the app shows the words silently); bad bodies are invalid_request', async () => {
  const off = await startHarness();
  const on = await startHarness({ lineVoice: fakeVoice().voice });
  try {
    const res = await off.request('POST', '/v2/voice/speak', { lines: ['hello'] }, { Authorization: `Bearer ${off.asUser(USER)}` });
    assert.equal(res.status, 502);
    assert.equal((res.body as { error: { code: string } }).error.code, 'upstream_unavailable');
    const auth = { Authorization: `Bearer ${on.asUser(USER)}` };
    for (const bad of [{ lines: [] }, { lines: ['   '] }, { lines: ['a'.repeat(MAX_LINE_UNITS + 1)] }, { lines: Array(MAX_LINES + 1).fill('hi') }, { lines: 'hello' }, { lines: ['hi\u0000there'] }, { lines: ['hi'], voiceId: 'x' }, {}]) {
      const r = await on.request('POST', '/v2/voice/speak', bad, auth);
      assert.equal(r.status, 400, JSON.stringify(bad).slice(0, 60));
    }
    assert.equal((await on.request('POST', '/v2/voice/speak', { lines: ['hello'] }, {})).status, 401);
  } finally {
    await off.close();
    await on.close();
  }
});
