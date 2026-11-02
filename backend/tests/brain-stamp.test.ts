/**
 * BE.meta-sha addendum: the brain's stamp on /v2/meta. Read from the brain's
 * /health through the agent client, cached a minute (an answer and a failure
 * alike), never thrown, never slow: a brain that hangs costs one short
 * timeout and then `unknown`.
 */
import assert from 'node:assert/strict';
import test from 'node:test';
import { createBrainStamp } from '../src/doors/brain-stamp.js';
import { startHarness } from './support/harness.js';
import { DOOR_LIMITS } from '../src/doors/limits.js';

const BRAIN = { commit: '9c1e2d3f4a5b6c7d8e9f0a1b2c3d4e5f6a7b8c9d', builtAt: '2026-10-21T07:35:00.000Z' };
const UNKNOWN = { commit: 'unknown', builtAt: 'unknown' };

function fakeAgent(answer: () => Promise<unknown>) {
  const calls: { path: string; timeoutMs: number; retry: string }[] = [];
  return {
    calls,
    agent: { get: async <T>(path: string, opts: { timeoutMs: number; retry: string }) => { calls.push({ path, ...opts }); return (await answer()) as T; } },
  };
}

test('the stamp is read from /health once, with the short timeout and no retry, then cached for a minute', async () => {
  const clock = { now: 1_000_000 };
  const f = fakeAgent(async () => ({ status: 'ok', ...BRAIN, secret: 'never copied' }));
  const stamp = createBrainStamp({ agent: f.agent, now: () => clock.now });
  assert.deepEqual(await stamp.read(), BRAIN);
  assert.deepEqual(await stamp.read(), BRAIN);
  assert.deepEqual(f.calls, [{ path: '/health', timeoutMs: 1500, retry: 'none' }]);
  clock.now += 59_000;
  await stamp.read();
  assert.equal(f.calls.length, 1, 'still cached');
  clock.now += 2_000;
  await stamp.read();
  assert.equal(f.calls.length, 2, 'read again after the minute');
});

test('any failure is unknown, cached like an answer, and never thrown', async () => {
  const clock = { now: 0 };
  let fail = true;
  const f = fakeAgent(async () => { if (fail) throw new Error('brain down'); return BRAIN; });
  const stamp = createBrainStamp({ agent: f.agent, now: () => clock.now, ttlMs: 100 });
  assert.deepEqual(await stamp.read(), UNKNOWN);
  assert.deepEqual(await stamp.read(), UNKNOWN);
  assert.equal(f.calls.length, 1, 'a failing brain is not hammered');
  fail = false;
  clock.now = 101;
  assert.deepEqual(await stamp.read(), BRAIN, 'recovers after the cache expires');
});

test('a health body without a readable stamp, or not an object, is unknown field by field', async () => {
  for (const body of [{ status: 'ok' }, 'ok', null, 42, { commit: 'main', builtAt: 'yesterday' }]) {
    const stamp = createBrainStamp({ agent: fakeAgent(async () => body).agent, now: () => 0 });
    assert.deepEqual(await stamp.read(), UNKNOWN, JSON.stringify(body));
  }
  const half = createBrainStamp({ agent: fakeAgent(async () => ({ commit: BRAIN.commit })).agent, now: () => 0 });
  assert.deepEqual(await half.read(), { commit: BRAIN.commit, builtAt: 'unknown' });
});

test('concurrent reads share one fetch', async () => {
  let resolve!: (v: unknown) => void;
  const f = fakeAgent(() => new Promise((r) => { resolve = r; }));
  const stamp = createBrainStamp({ agent: f.agent, now: () => 0 });
  const reads = Promise.all([stamp.read(), stamp.read(), stamp.read()]);
  resolve(BRAIN);
  assert.deepEqual(await reads, [BRAIN, BRAIN, BRAIN]);
  assert.equal(f.calls.length, 1);
});

test('over HTTP: a brain that hangs makes meta answer unknown after the timeout, and meta still answers under the limit', async () => {
  const h = await startHarness({ agentRoutes: { 'GET /health': () => 'hang' } });
  try {
    const started = Date.now();
    const res = await h.request('GET', '/v2/meta');
    assert.equal(res.status, 200);
    assert.deepEqual((res.body as { data: { brain: unknown } }).data.brain, UNKNOWN);
    assert.ok(Date.now() - started < 5_000, 'bounded by the short timeout');
    assert.equal(h.agentCalls.length, 1);
    // A second ask within the minute does not go to the brain again.
    assert.equal((await h.request('GET', '/v2/meta')).status, 200);
    assert.equal(h.agentCalls.length, 1);
    assert.ok(DOOR_LIMITS.buckets.read[0]!.max > 2);
  } finally {
    await h.close();
  }
});
