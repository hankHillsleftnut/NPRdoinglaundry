// node --test scripts/snapshots/compare.test.mjs   (Linux CI, no simulator, no ImageMagick needed)
// Pixel diffs inform; loading/content slot frames enforce layout stability.
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, writeFileSync, mkdirSync, readFileSync, existsSync, rmSync, chmodSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';
import { compareDirs, renderReport, slotReport, slotJudge } from './compare.mjs';

const png = (seed) => Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, seed]);
const fixtures = [];
after(() => { for (const root of fixtures) rmSync(root, { recursive: true, force: true }); });
const setup = (before, after) => {
  const root = mkdtempSync(join(tmpdir(), 'snap-'));
  fixtures.push(root);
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

test('ImageMagick counts differing pixels and creates a side-by-side strip', () => {
  const fixture = setup({ 'JR-1__full__light.png': 1 }, { 'JR-1__full__light.png': 2 });
  const bin = join(fixture.root, 'bin');
  mkdirSync(bin);
  // Isolate the command contract from the optional ImageMagick installation.
  for (const [name, script] of Object.entries({
    compare: '#!/bin/sh\n[ "$1" = "-version" ] && exit 0\n[ "$5" = "null:" ] || exit 2\nprintf 7 >&2\nexit 1\n',
    convert: '#!/bin/sh\n[ "$3" = "+append" ] || exit 2\nprintf strip > "$4"\n',
  })) {
    const file = join(bin, name);
    writeFileSync(file, script);
    chmodSync(file, 0o755);
  }
  const result = spawnSync(process.execPath, [new URL('./compare.mjs', import.meta.url).pathname,
    fixture.b, fixture.a, '--out', fixture.out], { encoding: 'utf8', env: { PATH: bin } });
  assert.equal(result.status, 0, result.stderr);
  assert.match(readFileSync(join(fixture.out, 'report.md'), 'utf8'), /7 px/);
  assert.equal(readFileSync(join(fixture.out, 'diff/JR-1__full__light.png'), 'utf8'), 'strip');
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

const states = JSON.parse(readFileSync(new URL('./states.json', import.meta.url), 'utf8'));
const frame = { x: 0, y: 120, width: 402, height: 300 };
const pair = (loading = frame, content = frame, state = 'full') => ({
  'JR-1__loading__light': loading ? { 'slot.journal.thread': loading } : {},
  [`JR-1__${state}__light`]: content ? { 'slot.journal.thread': content } : {},
});

test('identical frames and exactly 1 pt in each dimension pass', () => {
  assert.equal(slotJudge(pair(), states).failures.length, 0);
  for (const dimension of ['x', 'y', 'width', 'height']) {
    for (const delta of [-1, 1]) {
      assert.equal(slotJudge(pair({ ...frame, [dimension]: frame[dimension] + delta }), states).failures.length, 0);
    }
  }
});

test('more than 1 pt in any dimension fails and names which side moved', () => {
  for (const dimension of ['x', 'y', 'width', 'height']) {
    for (const delta of [-1.01, 1.01]) {
      const result = slotJudge(pair({ ...frame, [dimension]: frame[dimension] + delta }), states);
      assert.equal(result.failures.length, 1);
      assert.match(result.failures[0], /JR-1.*slot.journal.thread.*loading vs full/);
      assert.ok(result.failures[0].includes(dimension));
      assert.match(result.failures[0], /loading.*content/);
    }
  }
});

test('loading-only slots fail; content-only slots warn; screens without slots are named', () => {
  assert.equal(slotJudge(pair(frame, null), states).failures.length, 1);
  const contentOnly = slotJudge(pair(null, frame), states);
  assert.equal(contentOnly.failures.length, 0);
  assert.equal(contentOnly.warnings.length, 1);
  const result = slotJudge({ ...pair(), 'PI0__loading__dark': {}, 'PI0__full__dark': {} }, states);
  assert.match(result.report, /PI0.*no slots declared/);
  assert.match(slotJudge({}, states).report, /no slots declared/);
});

test('only matching screen and appearance with loading and canonical content are judged', () => {
  for (const frames of [
    { 'JR-1__loading__light': pair()['JR-1__loading__light'] },
    pair(frame, frame, 'empty'),
    { 'JR-1__loading__light': pair()['JR-1__loading__light'], 'JR-1__full__dark': {} },
    { 'JR-1__loading__light': pair()['JR-1__loading__light'], 'JR-2__full__light': {} },
  ]) assert.equal(slotJudge(frames, states).failures.length, 0);
  assert.equal(slotJudge(pair(frame, { ...frame, height: 302 }, 'rest'), states).failures.length, 1);
});

test('per-screen skeleton/content words extend canonical pairs in both appearances', () => {
  for (const appearance of ['light', 'dark']) {
    const frames = {
      [`PI2__printing__${appearance}`]: { 'slot.card': frame },
      [`PI2__ready__${appearance}`]: { 'slot.card': { ...frame, height: 302 } },
    };
    const result = slotJudge(frames, states);
    assert.equal(result.failures.length, 1);
    assert.match(result.report, /PI2.*slot.card.*printing vs ready/);
    assert.match(result.report, /1 loading\/content pair\(s\) judged/);
  }
  const mixed = {
    'PI2__loading__light': { 'slot.card': frame },
    'PI2__ready__light': { 'slot.card': { ...frame, width: 404 } },
  };
  assert.equal(slotJudge(mixed, states).failures.length, 1);
});

test('unjudged screens with slots are listed without claiming no layout jumps', () => {
  const unpaired = { 'JR-1__loading__light': pair()['JR-1__loading__light'] };
  const result = slotJudge(unpaired, states);
  assert.match(result.report, /JR-1.*not judged.*no captured loading\/content pair/);
  assert.match(result.report, /0 loading\/content pair\(s\) judged/);
  assert.doesNotMatch(result.report, /No layout jumps/);
  const mixed = slotJudge({ ...pair(), 'PI2__printing__dark': { 'slot.card': frame } }, states);
  assert.match(mixed.report, /PI2.*dark.*not judged/);
  assert.match(mixed.report, /1 loading\/content pair\(s\) judged/);
});

const cli = (frames, enforce) => {
  const fixture = setup({ 'JR-1__full__light.png': 1 }, { 'JR-1__full__light.png': 2 });
  writeFileSync(join(fixture.a, 'frames.json'), JSON.stringify(frames));
  const result = spawnSync(process.execPath, [
    new URL('./compare.mjs', import.meta.url).pathname, fixture.b, fixture.a,
    '--out', fixture.out, ...(enforce ? ['--enforce'] : []),
  ], { encoding: 'utf8' });
  return { ...result, report: readFileSync(join(fixture.out, 'report.md'), 'utf8') };
};

test('CLI reads frames.json; enforcement alone makes layout failures exit 1 with the slot named', () => {
  for (const enforce of [false, true]) {
    const result = cli(pair({ ...frame, height: 298 }), enforce);
    assert.equal(result.status, enforce ? 1 : 0, result.stderr);
    assert.match(result.report, /## layout jump/);
    assert.match(result.report, /FAIL.*JR-1.*slot.journal.thread.*loading vs full.*height/);
    assert.match(result.report, /1 changed/);
  }
});

test('CLI enforcement leaves warnings, no slots, missing content and pixel diffs informational', () => {
  for (const frames of [pair(), pair(null, frame), pair(null, null), { 'JR-1__loading__light': pair()['JR-1__loading__light'] }]) {
    const result = cli(frames, true);
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.report, /1 changed/);
  }
  assert.match(cli(pair(null, frame), true).report, /WARN.*slot.journal.thread/);
  assert.match(cli(pair(null, null), true).report, /no slots declared/);
});

test('run.sh enforces PR comparisons, leaves smoke informational and preserves capture failures', () => {
  const script = readFileSync(new URL('./run.sh', import.meta.url), 'utf8');
  const comparison = script.slice(script.indexOf('ENFORCE=()'));
  for (const smoke of ['', '--smoke']) {
    for (const captureRC of [0, 3]) {
      const result = spawnSync('/bin/bash', ['-c', `
        set -euo pipefail
        SMOKE="$1"; RC="$2"; HERE=snapshots; OUT=output
        node() { printf '%s\\n' "$@"; }
        ${comparison}
      `, 'test', smoke, String(captureRC)], { encoding: 'utf8' });
      assert.equal(result.status, captureRC, result.stderr);
      assert.equal(result.stdout.includes('--enforce'), !smoke);
    }
  }
  const failure = spawnSync('/bin/bash', ['-c', `
    set -euo pipefail
    SMOKE=""; RC=0; HERE=snapshots; OUT=output
    node() { return 1; }
    ${comparison}
  `], { encoding: 'utf8' });
  assert.equal(failure.status, 1, failure.stderr);
  const both = spawnSync('/bin/bash', ['-c', `
    set -euo pipefail
    SMOKE=""; RC=3; HERE=snapshots; OUT=output
    node() { return 1; }
    ${comparison}
  `], { encoding: 'utf8' });
  assert.notEqual(both.status, 0);
  assert.match(both.stdout, /capture run reported failures \(rc=3\)/);
  assert.match(both.stdout, /comparison reported failures \(rc=1\)/);
});
