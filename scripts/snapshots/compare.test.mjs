// node --test scripts/snapshots/compare.test.mjs   (Linux CI, no simulator, no ImageMagick needed)
// P.snapshots.a acceptance: bytes equal = unchanged, otherwise changed; new and removed cases are listed;
// the report carries the counts, the cut and the missing states; it never fails (exit 0). The slot-frame
// rule (a skeleton 1.01 pt off fails) is P.snapshots.b: here frames.json is read and reported only.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, writeFileSync, mkdirSync, readFileSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { compareDirs, renderReport, slotReport } from './compare.mjs';

const png = (seed) => Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, seed]);
const setup = (before, after) => {
  const root = mkdtempSync(join(tmpdir(), 'snap-'));
  const b = join(root, 'before');
  const a = join(root, 'after');
  const out = join(root, 'out');
  mkdirSync(b); mkdirSync(a); mkdirSync(out);
  for (const [name, seed] of Object.entries(before)) writeFileSync(join(b, name), png(seed));
  for (const [name, seed] of Object.entries(after)) writeFileSync(join(a, name), png(seed));
  return { root, b, a, out };
};

test('identical bytes are unchanged; different bytes are changed; new and removed are listed', async () => {
  const { b, a, out } = setup(
    { 'JR-1__full__light.png': 1, 'JR-1__full__dark.png': 2, 'JR-1__loading__light.png': 3 },
    { 'JR-1__full__light.png': 1, 'JR-1__full__dark.png': 9, 'PI0__splash__light.png': 4 },
  );
  const r = await compareDirs(b, a, out, { magick: false });
  assert.deepEqual(r.unchanged, ['JR-1__full__light']);
  assert.deepEqual(r.changed.map((c) => c.case), ['JR-1__full__dark']);
  assert.deepEqual(r.added, ['PI0__splash__light']);
  assert.deepEqual(r.removed, ['JR-1__loading__light']);
  assert.equal(r.changed[0].pixels, null, 'without ImageMagick the pixel count is unknown, just "changed"');
});

test('a baseline case the matrix did not select is not "removed" (a zero-case matrix removes nothing)', async () => {
  const { b, a, out } = setup({ 'JR-1__full__light.png': 1, 'PI0__splash__light.png': 2 }, {});
  const none = await compareDirs(b, a, out, { magick: false, expected: [] });
  assert.deepEqual(none.removed, []);
  const some = await compareDirs(b, a, out, { magick: false, expected: ['JR-1__full__light'] });
  assert.deepEqual(some.removed, ['JR-1__full__light']);
});

test('no before folder: every case is new, nothing fails', async () => {
  const { root, a, out } = setup({}, { 'PI0__splash__light.png': 1 });
  const r = await compareDirs(join(root, 'nope'), a, out, { magick: false });
  assert.deepEqual(r.added, ['PI0__splash__light']);
  assert.deepEqual(r.changed, []);
  assert.equal(r.exitCode, 0);
});

test('the report names the counts, the cut and the missing states, and is informational', async () => {
  const { b, a, out } = setup({ 'JR-1__full__light.png': 1 }, { 'JR-1__full__light.png': 2 });
  const matrix = {
    screens: ['JR-1'], cut: ['PI0', 'PI1'], reason: 'Features/Journal touched; cut to 12',
    missing: { 'JR-1': ['empty'] }, uncategorised: { 'JR-1': ['voice'] },
    cases: [{ screen: 'JR-1', state: 'full', appearance: 'light' }],
  };
  const r = await compareDirs(b, a, out, { magick: false });
  const md = renderReport(r, matrix, { slots: slotReport({}) });
  assert.match(md, /1 changed/);
  assert.match(md, /0 unchanged/);
  assert.match(md, /cut.*PI0, PI1/s);
  assert.match(md, /JR-1.*empty/s);
  assert.match(md, /voice/);
  assert.match(md, /no slots declared/);
  assert.match(md, /informational/i);
  assert.equal(r.exitCode, 0);
  writeFileSync(join(out, 'report.md'), md);
  assert.ok(existsSync(join(out, 'report.md')));
  assert.equal(readFileSync(join(out, 'report.md'), 'utf8'), md);
});

test('frames.json is read and listed per screen, never judged (that is .b)', () => {
  const frames = {
    'JR-1__loading__light': { 'slot.journal.thread': { x: 0, y: 120, width: 402, height: 300 } },
    'JR-1__full__light': { 'slot.journal.thread': { x: 0, y: 122, width: 402, height: 300 } },
  };
  const s = slotReport(frames);
  assert.ok(s.includes('slot.journal.thread'));
  assert.ok(!/fail/i.test(s));
  assert.equal(slotReport({}), 'no slots declared');
});
