import { test } from 'node:test';
import assert from 'node:assert/strict';
import { alarm } from './alarm.mjs';

test('creates one issue per metric, comments and updates an existing open issue', () => {
  const calls = [];
  const gh = args => {
    calls.push(args);
    if (args[0] === 'label' && args[1] === 'list') return '[{"name":"perf"}]';
    return args[1] === 'list' ? '[{"number":12,"title":"perf: launchMs +30% vs last week (nightly 2026-10-28)"}]' : '';
  };
  alarm({ date: '2026-11-04' }, [{ metric: 'launchMs', percent: 21 }, { metric: 'tapToPlayingMs', percent: 30 }], 'report.md', gh);
  assert.equal(calls.filter(c => c[1] === 'create').length, 1);
  assert.equal(calls.filter(c => c[1] === 'comment').length, 1);
  assert.equal(calls.filter(c => c[1] === 'edit').length, 1);
  assert.ok(calls.at(-1).includes('perf: tapToPlayingMs +30% vs last week (nightly 2026-11-04)'));
});
test('no alarms makes no gh requests', () => {
  alarm({}, [], '', () => { assert.fail('unexpected request'); });
});
test('creates the perf issue label on the first alarm', () => {
  const calls = [];
  alarm({ date: '2026-11-04' }, [{ metric: 'launchMs', percent: 30 }], 'report.md', args => {
    calls.push(args);
    return args[1] === 'list' ? '[]' : '';
  });
  assert.equal(calls.filter(args => args[0] === 'label' && args[1] === 'create').length, 1);
});
