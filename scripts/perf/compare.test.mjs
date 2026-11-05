import { test } from 'node:test';
import assert from 'node:assert/strict';
import { compare } from './compare.mjs';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';
const run = (value, date = '2026-11-04') => ({ date, sha: 'abc', device: 'iPhone 17 Pro', metrics: { launchMs: value, tapToPlayingMs: value, ...Object.fromEntries(['journalScroll', 'drawerScroll', 'libraryScroll'].map(k => [k, { hitchMsPerS: value, durationMs: value }])) } });
const before = run(1000, '2026-10-28');
test('19% worse passes; 21% fails; better never alarms', () => {
  assert.equal(compare(run(1190), before).code, 0);
  assert.equal(compare(run(1210), before).code, 1);
  assert.equal(compare(run(800), before).code, 0);
});
test('absolute floors ignore small increases', () => {
  const today = run(12.1), week = run(10, '2026-10-28');
  for (const key of ['journalScroll', 'drawerScroll', 'libraryScroll']) today.metrics[key].hitchMsPerS = 0.5;
  const result = compare(today, week);
  assert.equal(result.code, 0);
  assert.match(result.report, /within floor/);
});
test('missing week is baseline; stale week fails validation', () => {
  assert.match(compare(run(10), null).report, /baseline week, no alarm/);
  assert.equal(compare(run(10), null).code, 0);
  assert.equal(compare(run(10), run(10, '2026-10-27')).code, 2);
});
test('missing metric is named', () => {
  const today = run(1000); delete today.metrics.launchMs;
  const result = compare(today, before);
  assert.equal(result.code, 2); assert.match(result.report, /missing metric: launchMs/);
});
test('noisy host skips alarms; yesterday is informational', () => {
  assert.equal(compare({ ...run(2000), loadAverage: 4.1 }, before).code, 0);
  assert.match(compare({ ...run(2000), loadAverage: 4.1 }, before).report, /noisy host/);
  assert.equal(compare(run(1210), before, run(2000, '2026-11-03')).code, 1);
});
test('threshold and floor boundaries are strict; a missing baseline metric fails', () => {
  assert.equal(compare(run(1200), before).code, 0);
  const week = run(1000, '2026-10-28'), today = run(1000);
  week.metrics.tapToPlayingMs = 100;
  today.metrics.tapToPlayingMs = 150;
  assert.equal(compare(today, week).code, 0);
  today.metrics.tapToPlayingMs = 151;
  assert.equal(compare(today, week).code, 1);
  delete week.metrics.drawerScroll.durationMs;
  assert.match(compare(today, week).report, /last week missing metric: drawerScroll.durationMs/);
});
test('CLI writes report and alarms and exits 1 on regression, 0 without a baseline', () => {
  const dir = mkdtempSync(fileURLToPath(new URL('./compare-test-', import.meta.url)));
  try {
    const today = join(dir, 'today.json'), week = join(dir, 'week.json');
    writeFileSync(today, JSON.stringify(run(1210)));
    writeFileSync(week, JSON.stringify(before));
    const invoke = () => spawnSync(process.execPath, [fileURLToPath(new URL('./compare.mjs', import.meta.url)), today, week], { encoding: 'utf8' });
    assert.equal(invoke().status, 1);
    assert.match(readFileSync(join(dir, 'report.md'), 'utf8'), /ALARM/);
    assert.equal(JSON.parse(readFileSync(join(dir, 'alarms.json'))).length, 8);
    rmSync(week);
    assert.equal(invoke().status, 0);
    assert.match(readFileSync(join(dir, 'report.md'), 'utf8'), /baseline week, no alarm/);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});
