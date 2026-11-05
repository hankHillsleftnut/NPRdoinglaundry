import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { extract } from './extract.mjs';
const fixture = JSON.parse(readFileSync(new URL('./fixtures/result.json', import.meta.url)));
test('xcresult measurements produce five test medians with normalized units', () => {
  const result = extract(fixture);
  assert.equal(result.metrics.launchMs, 300);
  assert.equal(result.metrics.tapToPlayingMs, 80);
  for (const key of ['journalScroll', 'drawerScroll', 'libraryScroll']) {
    assert.deepEqual(result.metrics[key], { hitchMsPerS: 2, durationMs: 600, hitchCount: 3 });
  }
});
test('attachment medians are an independent fallback', () => {
  const metrics = extract(fixture).metrics;
  assert.deepEqual(extract({ attachments: [{ name: 'perf.json', content: JSON.stringify({ metrics }) }] }).metrics, metrics);
});
test('missing metrics fail loudly', () => {
  assert.throws(() => extract({}), /missing metric/);
});
test('actual attachment measurement lines recover medians without metric summary nodes', () => {
  const tests = fixture.tests._values.map(test => ({
    name: 'perf.json',
    content: JSON.stringify({ test: test.testIdentifier._value.match(/test(\w+)\(/)[1].replace(/^./, c => c.toLowerCase()), measurements: test.performanceMetrics._values }),
  }));
  assert.deepEqual(extract({ attachments: tests }).metrics, extract(fixture).metrics);
});
