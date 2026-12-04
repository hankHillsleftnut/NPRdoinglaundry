// node --test design-system/tools/check-spacing-levels.test.mjs
// F620: the warn-only spacing-level check. Levels, scaled levels and 0 pass; raw steps, sizes and literals are listed;
// comments, strings, declarations and opted-out lines are not; the real scan runs and the CLI never fails.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { existsSync } from 'node:fs';
import { checkText, defaultTargets, isLevel, scanTree } from './check-spacing-levels.mjs';

const values = (text) => checkText(text).map((w) => w.value);

test('gap levels, scaled levels and 0 pass', () => {
  for (const v of ['RSpace.optical', 'RSpace.inside', 'RSpace.pair', 'RSpace.item', 'RSpace.group', 'RSpace.section',
    'space.pair', 'scaled.item', 'self.space.inside', 'RSpace.pair(at: size)', '0', '.zero', 'RDimension.space0',
    'compact ? RSpace.item : RSpace.group', '(on ? space.pair : 0)']) {
    assert.ok(isLevel(v), v);
  }
});

test('raw steps, sizes, inset values and literals are listed', () => {
  for (const v of ['RDimension.space2', 'RDimension.space4', 'RDimension.sizeBorderRing', 'RInset.card', '8', 'gap',
    'Self.gap', 'layout.item', 'metrics.pair', 'RSpace.pair + 2', 'compact ? RSpace.item : RDimension.space5', 'RSpace.page']) {
    assert.ok(!isLevel(v), v);
  }
});

test('finds call sites with their lines; skips comments, strings, declarations and opt-outs', () => {
  const text = [
    'VStack(spacing: RDimension.space2) {', // 1: listed
    '    HStack(alignment: .top, spacing: RSpace.pair) {}', // 2: passes
    '    // VStack(spacing: RDimension.space4)', // 3: comment
    '    Text("spacing: 4")', // 4: string
    '    LazyVStack(spacing: compact ? RDimension.space5 : RDimension.space6) {}', // 5: listed
    '}',
    'init(spacing: CGFloat = RDimension.space2) {}', // 7: declaration
    'var spacing: CGFloat { 4 }', // 8: declaration
    'VStack(spacing: Geo.gap) {} // spacing-ok: the calendar grid', // 9: opted out
    'VStack(spacing: 0) {}', // 10: passes
    'Grid(horizontalSpacing: RDimension.space4, verticalSpacing: RSpace.item) {}', // 11: horizontal listed
  ].join('\n');
  assert.deepEqual(checkText(text), [
    { line: 1, value: 'RDimension.space2' },
    { line: 5, value: 'compact ? RDimension.space5 : RDimension.space6' },
    { line: 11, value: 'RDimension.space4' },
  ]);
  assert.deepEqual(values('/* VStack(spacing: 8) */ VStack(spacing: 8)'), ['8']);
});

test('the real tree scans, and the CLI warns without failing', () => {
  assert.ok(defaultTargets.every((p) => existsSync(p)), 'the scan reaches the Swift tree (a percent-encoded root would find nothing)');
  assert.ok(Array.isArray(scanTree()));
  const out = execFileSync('node', [fileURLToPath(new URL('./check-spacing-levels.mjs', import.meta.url))], { encoding: 'utf8' });
  assert.match(out, /\d+ spacing argument\(s\) not on a gap level/);
});
