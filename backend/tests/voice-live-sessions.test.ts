/**
 * How a live voice session ends (contract 08 §4): at ten minutes, when the person opens another, and when the
 * server stops; what is given back to the daily cap; and what is asked of OpenAI to end one.
 */
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import type { AddressInfo } from 'node:net';
import test from 'node:test';
import { MemoryLimiter } from '../src/doors/limits.js';
import { nodeSocket, openAILiveEngines, type LiveEngine, type LiveSocket } from '../src/live/openai.js';
import { liveCostUsd, MAX_SESSION_SECONDS } from '../src/live/price.js';
import { createLiveSessions, END_RETRY_MS, END_TRIES, GRACE_SECONDS } from '../src/live/sessions.js';

const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const KEY = 'sk_test_not_a_real_key_0001';
const NOW = 1_000_000;
const tick = () => new Promise<void>((resolve) => { setImmediate(resolve); });
const near = (a: number, b: number) => assert.ok(Math.abs(a - b) < 1e-9, `${a} is not ${b}`);

/** An engine whose sessions end when asked, `refuse` times late. */
function fakeEngine(opts: { refuse?: number; seconds?: number | null } = {}) {
  const ends: string[] = [];
  const says = new Map<string, (seconds: number | null) => void>();
  let refuse = opts.refuse ?? 0;
  const engine: LiveEngine = {
    name: 'gpt-live',
    open: () => Promise.reject(new Error('not used')),
    hold(id, ended) {
      says.set(id, ended);
      return {
        async end() {
          ends.push(id);
          if (refuse-- > 0) return false;
          if (opts.seconds !== undefined) ended(opts.seconds);
          return true;
        },
      };
    },
  };
  return { engine, ends, says };
}

function setup() {
  const limiter = new MemoryLimiter();
  const notes: string[] = [];
  const timers: { ms: number; run: () => void; off: boolean }[] = [];
  const sessions = createLiveSessions({
    limiter, now: () => NOW, note: (line) => notes.push(line),
    after: (ms, run) => { const t = { ms, run, off: false }; timers.push(t); return () => { t.off = true; }; },
  });
  /** What the door does: count the longest session, then hand it over. */
  const start = (engine: LiveEngine, id = 'live_1', userId = USER) => {
    limiter.recordSpend(userId, liveCostUsd('gpt-live', MAX_SESSION_SECONDS), NOW);
    sessions.started(userId, { engine: 'gpt-live', id, sdp: 'v=0' }, engine);
  };
  return { limiter, notes, timers, sessions, start, spent: (id = USER) => limiter.spentToday(id, NOW) };
}

test('a session is ended a few seconds after ten minutes, and its real length is what is counted', async () => {
  const s = setup();
  const { engine, ends } = fakeEngine({ seconds: 600 });
  s.start(engine);
  assert.equal(s.timers[0]!.ms, (MAX_SESSION_SECONDS + GRACE_SECONDS) * 1000);
  assert.equal(ends.length, 0);
  s.timers[0]!.run();
  await tick();
  assert.deepEqual(ends, ['live_1']);
  assert.equal(s.sessions.count(), 0);
  near(s.spent(), liveCostUsd('gpt-live', 600));
});

test('the phone ends it early: the unused part goes back, once, and the timer is off', () => {
  const s = setup();
  const { engine, says } = fakeEngine();
  s.start(engine);
  says.get('live_1')!(120);
  says.get('live_1')!(0);
  near(s.spent(), liveCostUsd('gpt-live', 120));
  assert.equal(s.timers[0]!.off, true);
  assert.deepEqual(s.notes, ['[live] gpt-live session ended (120 s, about $0.10)']);
});

test('a length nobody can tell keeps the full cost', () => {
  const s = setup();
  const { engine, says } = fakeEngine();
  s.start(engine);
  says.get('live_1')!(null);
  near(s.spent(), liveCostUsd('gpt-live', MAX_SESSION_SECONDS));
});

test('opening another session ends the first one of the same person only', async () => {
  const s = setup();
  const { engine, ends } = fakeEngine();
  s.start(engine, 'live_1');
  s.start(engine, 'live_other', OTHER);
  s.start(engine, 'live_2');
  await tick();
  assert.deepEqual(ends, ['live_1']);
  assert.equal(s.sessions.count(), 2);
});

test('an ending that is not confirmed is tried again, then said out loud, never kept quiet', async () => {
  const s = setup();
  const late = fakeEngine({ refuse: 1, seconds: 605 });
  s.start(late.engine);
  s.timers[0]!.run();
  await tick();
  assert.equal(s.timers[1]!.ms, END_RETRY_MS);
  s.timers[1]!.run();
  await tick();
  assert.equal(late.ends.length, 2);
  assert.equal(s.sessions.count(), 0);

  const never = fakeEngine({ refuse: 99 });
  s.start(never.engine, 'live_2');
  void s.sessions.endAll();
  for (let i = 0; i < END_TRIES; i++) { await tick(); s.timers.at(-1)!.run(); }
  await tick();
  assert.equal(never.ends.length, END_TRIES);
  assert.equal(s.notes.at(-1), '[live] gpt-live session could not be confirmed ended');
});

test('a stopping server ends every session; with none open it does not wait', async () => {
  const s = setup();
  await s.sessions.endAll();
  const { engine, ends } = fakeEngine({ seconds: 10 });
  s.start(engine, 'live_1');
  s.start(engine, 'live_2', OTHER);
  await s.sessions.endAll();
  assert.deepEqual(ends, ['live_1', 'live_2']);
  assert.equal(s.sessions.count(), 0);
});

test('spend given back comes off the newest first and never goes below nothing', () => {
  const limiter = new MemoryLimiter();
  limiter.recordSpend(USER, 1, NOW);
  limiter.recordSpend(USER, 2, NOW + 1);
  limiter.refundSpend(USER, 2.5, NOW + 2);
  near(limiter.spentToday(USER, NOW + 2), 0.5);
  limiter.refundSpend(USER, 9, NOW + 2);
  limiter.refundSpend(OTHER, 9, NOW + 2);
  assert.equal(limiter.spentToday(USER, NOW + 2), 0);
  assert.equal(limiter.spentToday(OTHER, NOW + 2), 0);
});

/** OpenAI's end of the server-side WebSocket. */
class FakeSocket implements LiveSocket {
  sent: string[] = [];
  closed = false;
  private readonly runs: Record<string, ((event: { data: unknown }) => void)[]> = {};
  constructor(readonly url: string, readonly headers: Record<string, string>) {}
  addEventListener(type: string, run: (event: { data: unknown }) => void): void { (this.runs[type] ??= []).push(run); }
  fire(type: string, data?: unknown): void { for (const run of this.runs[type] ?? []) run({ data }); }
  say(event: unknown): void { this.fire('message', JSON.stringify(event)); }
  send(data: string): void { this.sent.push(data); }
  close(): void { this.closed = true; }
}

function gptLive() {
  const sockets: FakeSocket[] = [];
  const [engine] = openAILiveEngines({
    apiKey: KEY, liveModel: 'm', realtimeModel: 'r', voice: 'v', endTimeoutMs: 20,
    connect: (url, headers) => { const s = new FakeSocket(url, headers); sockets.push(s); return s; },
  });
  const ended: (number | null)[] = [];
  return { hold: engine!.hold('live_1', (seconds) => ended.push(seconds)), ended, sockets };
}

test('GPT-Live is followed from the start, and ended by asking and waiting for the confirmation', async () => {
  const { hold, ended, sockets } = gptLive();
  const socket = sockets[0]!;
  assert.equal(socket.url, 'wss://api.openai.com/v1/live/sessions/live_1/attach');
  assert.equal(socket.headers.Authorization, `Bearer ${KEY}`);
  socket.fire('open');
  const ending = hold.end();
  await tick();
  assert.deepEqual(socket.sent.map((s) => JSON.parse(s) as unknown), [{ type: 'session.close' }]);
  socket.say({ type: 'session.closed', reason: 'close_requested', usage: { seconds: 42 } });
  assert.equal(await ending, true);
  assert.deepEqual(ended, [42]);
  assert.equal(socket.closed, true);
  assert.equal(await hold.end(), true, 'asking again is harmless');
  assert.equal(sockets.length, 1);
});

test('GPT-Live: the last usage stands in when the goodbye has none; words and nonsense are ignored', () => {
  const { ended, sockets } = gptLive();
  const socket = sockets[0]!;
  socket.say({ type: 'session.usage.updated', usage: { seconds: 30 } });
  socket.say({ type: 'session.usage.updated', usage: { seconds: 'x' } });
  socket.say({ type: 'session.input_transcript.delta', delta: 'say "session.closed" out loud' });
  socket.fire('message', '"session.closed" not json');
  socket.fire('message', new ArrayBuffer(2));
  assert.deepEqual(ended, []);
  socket.say({ type: 'session.closed' });
  assert.deepEqual(ended, [30]);
});

test('GPT-Live: a dropped line is opened again to end the session; silence is not a confirmation', async () => {
  const { hold, sockets } = gptLive();
  // AbortSignal and socket timers may not hold the process open on their own.
  const keep = setTimeout(() => undefined, 1_000);
  sockets[0]!.fire('open');
  sockets[0]!.fire('close');
  const ending = hold.end();
  assert.equal(sockets.length, 2);
  sockets[1]!.fire('open');
  await tick();
  assert.equal(sockets[1]!.sent.length, 1);
  assert.equal(await ending, false);
  sockets[1]!.fire('error');
  const refused = hold.end();
  sockets[2]!.fire('error');
  assert.equal(await refused, false);
  clearTimeout(keep);
});

test('Realtime is ended by hanging up; already gone counts as ended, a refusal does not', async () => {
  const urls: string[] = [];
  const replies = [200, 404, 500, null];
  const [, engine] = openAILiveEngines({
    apiKey: KEY, liveModel: 'm', realtimeModel: 'r', voice: 'v',
    fetch: (async (url: string | URL | Request, init?: RequestInit) => {
      urls.push(`${init?.method} ${String(url)}`);
      const status = replies.shift();
      if (!status) throw new TypeError('fetch failed');
      return new Response(null, { status });
    }) as typeof fetch,
  });
  const hold = engine!.hold('rtc_1', () => assert.fail('a hang-up does not say how long the call was'));
  assert.deepEqual([await hold.end(), await hold.end(), await hold.end(), await hold.end()], [true, true, false, false]);
  assert.equal(urls[0], 'POST https://api.openai.com/v1/realtime/calls/rtc_1/hangup');
});

test("Node's own WebSocket really sends our key as a header", async () => {
  const server = createServer();
  const seen = new Promise<string | undefined>((resolve) => {
    server.on('upgrade', (req, socket) => { resolve(req.headers.authorization); socket.destroy(); });
  });
  await new Promise<void>((resolve) => { server.listen(0, '127.0.0.1', () => resolve()); });
  const socket = nodeSocket(`ws://127.0.0.1:${(server.address() as AddressInfo).port}/`, { Authorization: `Bearer ${KEY}` });
  const lost = new Promise<void>((resolve) => { socket.addEventListener('error', () => resolve()); });
  assert.equal(await seen, `Bearer ${KEY}`);
  await lost;
  await new Promise<void>((resolve) => { server.close(() => resolve()); });
});
