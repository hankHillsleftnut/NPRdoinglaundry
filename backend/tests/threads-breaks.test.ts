/**
 * Break detection's rule (change 36, F137), with fake models: which rule
 * decides, that it never throws, that it leans to "same" on any failure, and
 * that the bar file was frozen with the shape the eval reads. The real models'
 * scores are in tests/fixtures/gates/thread-breaks.result.*.json.
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { BREAK_RULES, clockDecision, cosineDistance, detectBreak, parseVerdict, wordCount, type BreakModels, type JournalTail } from '../src/threads/breaks.js';

const AT = '2026-11-14T10:00:00.000Z';
const tail = (over: Partial<JournalTail> = {}): JournalTail => ({ threadId: 't1', lastAtIso: '2026-11-14T09:50:00.000Z', recent: ['Writing my talk for the meetup.'], ...over });
/** Vectors: 'near' sits at distance 0 from the thread, 'far' at distance 1. */
function models(opts: { distance?: number; verdict?: 'same' | 'new'; embedFails?: boolean; judgeFails?: boolean; judgeHangs?: boolean } = {}) {
  const calls = { embed: 0, judge: 0 };
  const d = opts.distance ?? 0.9;
  const m: BreakModels = {
    async embed(texts) {
      calls.embed += 1;
      if (opts.embedFails) throw new Error('down');
      assert.equal(texts.length, 2);
      // Two unit vectors at the requested cosine distance.
      const cos = 1 - d;
      return [[1, 0], [cos, Math.sqrt(Math.max(0, 1 - cos * cos))]];
    },
    async judge(_thread, _next, { signal }) {
      calls.judge += 1;
      if (opts.judgeFails) throw new Error('down');
      if (opts.judgeHangs) await new Promise((_, reject) => signal.addEventListener('abort', () => reject(new Error('aborted'))));
      return opts.verdict ?? 'new';
    },
  };
  return { m, calls };
}
const LONG = 'Got the promotion today and I am so happy';

test('no earlier thread: a first thread, no model asked', async () => {
  const { m, calls } = models();
  const r = await detectBreak({ tail: null, nextText: LONG, nextAtIso: AT }, m);
  assert.deepEqual([r.breaks, r.reason, r.detail.rule], [true, 'first', 'first']);
  assert.deepEqual(calls, { embed: 0, judge: 0 });
});

test('a gap of 6 hours by the person\'s clock breaks; just under does not', async () => {
  const { m, calls } = models({ distance: 0.1 });
  const six = await detectBreak({ tail: tail({ lastAtIso: '2026-11-14T04:00:00.000Z' }), nextText: 'ok', nextAtIso: AT }, m);
  assert.deepEqual([six.breaks, six.reason, six.detail.gapSeconds], [true, 'gap', 21600]);
  assert.equal(calls.embed, 0, 'the clock decides alone');
  const under = await detectBreak({ tail: tail({ lastAtIso: '2026-11-14T04:00:01.000Z' }), nextText: LONG, nextAtIso: AT }, m);
  assert.equal(under.breaks, false);
});

test('a message sent offline is judged by when it was written, not when it arrived', () => {
  // Written 10 minutes after the last message, arriving hours later: no gap.
  assert.equal(clockDecision(tail(), '2026-11-14T10:00:00.000Z', 'ok')?.detail.rule, 'short');
  const r = clockDecision(tail(), '2026-11-14T10:00:00.000Z', LONG);
  assert.equal(r, null, 'no clock break: the topic check decides');
});

test('under 4 words never breaks on topic, and no model is asked', async () => {
  const { m, calls } = models({ distance: 0.99, verdict: 'new' });
  for (const text of ['ok', 'haha finally', 'Got the promotion!!!']) {
    const r = await detectBreak({ tail: tail(), nextText: text, nextAtIso: AT }, m);
    assert.deepEqual([r.breaks, r.detail.rule], [false, 'short'], text);
  }
  assert.deepEqual(calls, { embed: 0, judge: 0 });
});

test('below the gate: same, and the judge is not asked', async () => {
  const { m, calls } = models({ distance: BREAK_RULES.gate - 0.01, verdict: 'new' });
  const r = await detectBreak({ tail: tail(), nextText: LONG, nextAtIso: AT }, m);
  assert.deepEqual([r.breaks, r.detail.rule, r.detail.judge], [false, 'gate', null]);
  assert.deepEqual(calls, { embed: 1, judge: 0 });
});

test('at or past the gate the judge decides, with one call', async () => {
  for (const verdict of ['new', 'same'] as const) {
    const { m, calls } = models({ distance: BREAK_RULES.gate, verdict });
    const r = await detectBreak({ tail: tail(), nextText: LONG, nextAtIso: AT }, m);
    assert.deepEqual([r.breaks, r.reason, r.detail.judge, r.detail.rule], [verdict === 'new', verdict === 'new' ? 'topic' : null, verdict, 'judge']);
    assert.deepEqual(calls, { embed: 1, judge: 1 }, 'at most one model call per send (the bar)');
  }
});

test('the embedding fails: the message stays in the thread (a missed break is the cheap mistake)', async () => {
  const { m, calls } = models({ embedFails: true });
  const r = await detectBreak({ tail: tail(), nextText: LONG, nextAtIso: AT }, m);
  assert.deepEqual([r.breaks, r.detail.rule], [false, 'no_embedding']);
  assert.equal(calls.judge, 0);
});

test('the judge fails or hangs: the distance alone decides, against the higher fallback line', async () => {
  const near = await detectBreak({ tail: tail(), nextText: LONG, nextAtIso: AT }, models({ distance: BREAK_RULES.fallback - 0.05, judgeFails: true }).m);
  assert.deepEqual([near.breaks, near.detail.judge, near.detail.rule], [false, 'failed', 'fallback']);
  const far = await detectBreak({ tail: tail(), nextText: LONG, nextAtIso: AT }, models({ distance: BREAK_RULES.fallback + 0.05, judgeFails: true }).m);
  assert.deepEqual([far.breaks, far.reason], [true, 'topic']);
  const started = Date.now();
  const hung = await detectBreak({ tail: tail(), nextText: LONG, nextAtIso: AT }, models({ distance: 0.6, judgeHangs: true }).m, { ...BREAK_RULES, judgeTimeoutMs: 30 });
  assert.equal(hung.detail.judge, 'failed');
  assert.ok(Date.now() - started < 1000, 'the send path waits no longer than the budget');
});

test('detail is numbers and a verdict: never the words', async () => {
  const r = await detectBreak({ tail: tail(), nextText: LONG, nextAtIso: AT }, models({ distance: 0.7 }).m);
  assert.deepEqual(Object.keys(r.detail).sort(), ['distance', 'gapSeconds', 'judge', 'rule']);
  assert.ok(!JSON.stringify(r.detail).includes('promotion'));
});

test('helpers: cosine distance, word count, the judge\'s one word', () => {
  assert.equal(cosineDistance([1, 0], [1, 0]), 0);
  assert.equal(Math.round(cosineDistance([1, 0], [0, 1]) * 1000) / 1000, 1);
  assert.throws(() => cosineDistance([1], [1, 2]));
  assert.equal(wordCount('  two   words '), 2);
  assert.equal(parseVerdict('new'), 'new');
  assert.equal(parseVerdict('New.'), 'new');
  assert.equal(parseVerdict('same'), 'same');
  assert.equal(parseVerdict('I think this is new'), 'same', 'anything but the one word reads as same');
});

test('the bar was frozen with the shape the eval reads: 26 same, 24 new, unique ids, bars present', () => {
  const g = JSON.parse(readFileSync(join(__dirname, 'fixtures', 'gates', 'thread-breaks.json'), 'utf8')) as { bars: Record<string, unknown>; cases: Array<{ id: string; label: string; thread: string[]; next: string }> };
  assert.equal(g.cases.filter((c) => c.label === 'same').length, 26);
  assert.equal(g.cases.filter((c) => c.label === 'new').length, 24);
  assert.equal(new Set(g.cases.map((c) => c.id)).size, g.cases.length);
  for (const k of ['falseBreaksMax', 'caughtBreaksMinRate', 'accuracyMin', 'addedLatencyP95MsMax', 'modelCallsPerSendMax']) assert.ok(k in g.bars, k);
});

test('PR #407 review: what a failed or timed-out check already cost is still on the decision, so the door records it', async () => {
  const embedLine = { model: 'text-embedding-3-small', usd: 0.000002 };
  const judgeLine = { model: 'claude-haiku-5-5', usd: 0.00003 };
  const billed = (over: Partial<BreakModels>): BreakModels => ({
    async embed(_t, { onCost }) { onCost?.(embedLine); return [[1, 0], [0, 1]]; },
    async judge(_t, _n, { onCost }) { onCost?.(judgeLine); return 'new'; },
    ...over,
  });
  // The embedding was billed and came back unusable.
  const noVector = await detectBreak({ tail: tail(), nextText: LONG, nextAtIso: AT }, billed({ async embed(_t, { onCost }) { onCost?.(embedLine); return [[1, 0]]; } }));
  assert.deepEqual([noVector.detail.rule, noVector.cost], ['no_embedding', [embedLine]]);
  // The embedding was billed, then the judge failed after billing.
  const judgeDown = await detectBreak({ tail: tail(), nextText: LONG, nextAtIso: AT }, billed({ async judge(_t, _n, { onCost }) { onCost?.(judgeLine); throw new Error('down'); } }));
  assert.deepEqual([judgeDown.detail.rule, judgeDown.cost], ['fallback', [embedLine, judgeLine]]);
  // The embedding was billed, then the judge timed out.
  const hung = await detectBreak({ tail: tail(), nextText: LONG, nextAtIso: AT }, billed({ judge: (_t, _n, { signal }) => new Promise((_, reject) => signal.addEventListener('abort', () => reject(new Error('aborted')))) }), { ...BREAK_RULES, judgeTimeoutMs: 30 });
  assert.deepEqual([hung.detail.rule, hung.cost], ['fallback', [embedLine]]);
  // Under the gate: no judge, the embedding's cost stays.
  const gate = await detectBreak({ tail: tail(), nextText: LONG, nextAtIso: AT }, billed({ async embed(_t, { onCost }) { onCost?.(embedLine); return [[1, 0], [1, 0]]; } }));
  assert.deepEqual([gate.detail.rule, gate.cost], ['gate', [embedLine]]);
});
