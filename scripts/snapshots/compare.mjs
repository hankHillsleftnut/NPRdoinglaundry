// node scripts/snapshots/compare.mjs <before> <after> [--out dir] [--matrix matrix.json] [--frames frames.json] [--enforce]
// P.snapshots.a: for each case (<screen>__<state>__<light|dark>.png) present in both folders, bytes equal =
// unchanged, else changed (pixel count and a side-by-side PNG in <out>/diff/ when ImageMagick's `compare`
// exists, else just "changed"); new and removed cases are listed (removed = selected by the matrix, in the
// baseline, not shot; a zero-case matrix removes nothing). Writes <out>/report.md (counts, the cut,
// missing states, the changed list). Pixel diffs are informational. With --enforce, loading/content
// slot frame mismatches over 1 pt and slots missing from content fail (exit 1).
import { readdirSync, readFileSync, existsSync, mkdirSync, writeFileSync } from 'node:fs';
import { execFileSync, spawnSync } from 'node:child_process';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const pngs = (dir) => (existsSync(dir) ? readdirSync(dir).filter((f) => f.endsWith('.png')).sort() : []);
const caseName = (f) => f.replace(/\.png$/, '');

const hasMagick = () => spawnSync('compare', ['-version'], { stdio: 'ignore' }).status === 0;

/// Pixel count that differs, and a side-by-side PNG, through ImageMagick. null when unavailable.
const magickDiff = (a, b, out) => {
  try {
    const r = spawnSync('compare', ['-metric', 'AE', a, b, 'null:'], { encoding: 'utf8' });
    // `compare` produces a difference image; `convert +append` produces the review strip.
    const strip = spawnSync('convert', [a, b, '+append', out], { stdio: 'ignore' });
    if (strip.status !== 0) return null;
    const n = parseInt((r.stderr || '').trim(), 10);
    return Number.isFinite(n) ? n : null;
  } catch {
    return null;
  }
};

export const compareDirs = async (before, after, out, opts = {}) => {
  const magick = opts.magick ?? hasMagick();
  const b = new Set(pngs(before).map(caseName));
  const a = pngs(after).map(caseName);
  const result = { unchanged: [], changed: [], added: [], removed: [], magick, exitCode: 0 };
  if (magick) mkdirSync(join(out, 'diff'), { recursive: true });
  for (const c of a) {
    if (!b.has(c)) { result.added.push(c); continue; }
    const x = readFileSync(join(before, `${c}.png`));
    const y = readFileSync(join(after, `${c}.png`));
    if (x.equals(y)) { result.unchanged.push(c); continue; }
    let pixels = null;
    let diff = null;
    if (magick) {
      diff = join(out, 'diff', `${c}.png`);
      pixels = magickDiff(join(before, `${c}.png`), join(after, `${c}.png`), diff);
      if (!existsSync(diff)) diff = null;
    }
    result.changed.push({ case: c, pixels, diff });
  }
  // "removed" = a baseline case this run was meant to shoot and did not; with no case list, every missing one
  const expected = opts.expected ? new Set(opts.expected) : null;
  for (const c of b) if (!a.includes(c) && (!expected || expected.has(c))) result.removed.push(c);
  return result;
};

/// A plain listing of the `slot.*` frames per case.
export const slotReport = (frames) => {
  const cases = Object.keys(frames || {}).filter((k) => Object.keys(frames[k] || {}).length);
  if (!cases.length) return 'no slots declared';
  const lines = [];
  for (const c of cases.sort()) {
    for (const [slot, f] of Object.entries(frames[c])) {
      lines.push(`- ${c} · ${slot}: x ${f.x} y ${f.y} w ${f.width} h ${f.height}`);
    }
  }
  return lines.join('\n');
};

/// Judge only loading/content pairs from the same screen and appearance, in points.
export const slotJudge = (frames, states) => {
  const failures = [];
  const warnings = [];
  const lines = [];
  let judgedPairs = 0;
  const groups = new Map();
  for (const [name, slots] of Object.entries(frames || {})) {
    const [screen, state, appearance] = name.split('__');
    const key = `${screen} · ${appearance}`;
    if (!groups.has(key)) groups.set(key, { screen, cases: {} });
    groups.get(key).cases[state] = slots || {};
  }
  for (const [label, { screen, cases }] of groups) {
    if (!Object.values(cases).some((slots) => Object.keys(slots).length)) {
      lines.push(`- ${label}: no slots declared`);
      continue;
    }
    const perScreen = states.perScreen?.[screen] || {};
    const loadingStates = new Set([...states.canonical.loading, ...(perScreen.loading || [])]);
    const contentStates = new Set([...states.canonical.content, ...(perScreen.content || [])]);
    let pairs = 0;
    for (const loadingState of loadingStates) {
      if (!Object.hasOwn(cases, loadingState)) continue;
      for (const content of contentStates) {
        if (!Object.hasOwn(cases, content)) continue;
        const loadingSlots = cases[loadingState];
        const contentSlots = cases[content];
        if (!Object.keys(loadingSlots).length && !Object.keys(contentSlots).length) continue;
        pairs += 1;
        for (const slot of new Set([...Object.keys(loadingSlots), ...Object.keys(contentSlots)])) {
          const pairLabel = `${label} · ${slot} · ${loadingState} vs ${content}`;
          const loading = loadingSlots[slot];
          const loaded = contentSlots[slot];
          if (!loaded) {
            failures.push(`${pairLabel}: exists in loading only; missing from content`);
          } else if (!loading) {
            warnings.push(`${pairLabel}: exists in content only; missing from loading`);
          } else {
            const moved = ['x', 'y', 'width', 'height'].filter((side) => Math.abs(loading[side] - loaded[side]) > 1);
            if (moved.length) {
              failures.push(`${pairLabel}: ${moved.map((side) => `${side} loading ${loading[side]} → content ${loaded[side]}`).join(', ')}`);
            }
          }
        }
      }
    }
    judgedPairs += pairs;
    if (!pairs) lines.push(`- ${label}: not judged (no captured loading/content pair with slots)`);
  }
  lines.push(...failures.map((f) => `- FAIL ${f}`), ...warnings.map((w) => `- WARN ${w}`));
  if (!groups.size) lines.push('no slots declared');
  lines.push(`${judgedPairs} loading/content pair(s) judged.`);
  if (judgedPairs && !failures.length) lines.push('No layout jumps in the judged pairs.');
  return { failures, warnings, report: lines.join('\n') };
};

export const renderReport = (r, matrix = {}, extra = {}) => {
  const lines = [];
  lines.push('# snapshots (iPhone 17 Pro, light + dark)');
  lines.push('');
  lines.push('Pixel diffs are informational; shimmer and cursor blink change pixels run to run. Only slot layout jumps fail with --enforce.');
  lines.push('');
  lines.push(`**${r.changed.length} changed · ${r.unchanged.length} unchanged · ${r.added.length} new · ${r.removed.length} removed** (${r.magick ? 'ImageMagick pixel counts' : 'byte compare only; no ImageMagick'})`);
  lines.push('');
  if (matrix.reason) lines.push(`Selection: ${matrix.reason}.`);
  if (matrix.screens?.length) lines.push(`Screens: ${matrix.screens.join(', ')}.`);
  if (matrix.cut?.length) lines.push(`Cut (over the cap, not shot): ${matrix.cut.join(', ')}.`);
  lines.push('');
  if (matrix.missing && Object.keys(matrix.missing).length) {
    lines.push('## missing canonical states (information; P.state-coverage makes this a rule)');
    for (const [id, m] of Object.entries(matrix.missing)) lines.push(`- ${id}: ${m.join(', ')}`);
    lines.push('');
  }
  if (matrix.uncategorised && Object.keys(matrix.uncategorised).length) {
    lines.push('## states not in states.json (uncategorised, not shot)');
    for (const [id, u] of Object.entries(matrix.uncategorised)) lines.push(`- ${id}: ${u.join(', ')}`);
    lines.push('');
  }
  if (r.changed.length) {
    lines.push('## changed');
    for (const c of r.changed) lines.push(`- ${c.case}${c.pixels == null ? '' : ` (${c.pixels} px)`}${c.diff ? ` → diff/${c.case}.png` : ''}`);
    lines.push('');
  }
  if (r.added.length) { lines.push('## new (no before-image in snapshots-main)'); for (const c of r.added) lines.push(`- ${c}`); lines.push(''); }
  if (r.removed.length) { lines.push('## removed'); for (const c of r.removed) lines.push(`- ${c}`); lines.push(''); }
  lines.push('## layout jump');
  lines.push(extra.layout ?? 'no slots declared');
  lines.push('');
  lines.push('## slot frames');
  lines.push(extra.slots ?? 'no slots declared');
  lines.push('');
  return lines.join('\n');
};

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  const args = process.argv.slice(2);
  const take = (flag) => { const i = args.indexOf(flag); return i >= 0 ? args.splice(i, 2)[1] : null; };
  const out = take('--out');
  const matrixPath = take('--matrix');
  const framesPath = take('--frames');
  const enforceIndex = args.indexOf('--enforce');
  const enforce = enforceIndex >= 0;
  if (enforce) args.splice(enforceIndex, 1);
  const [before, after] = args;
  if (!before || !after) { console.error('usage: compare.mjs <before> <after> [--out dir] [--matrix matrix.json] [--frames frames.json] [--enforce]'); process.exit(2); }
  const outDir = out || after;
  mkdirSync(outDir, { recursive: true });
  const matrix = matrixPath && existsSync(matrixPath) ? JSON.parse(readFileSync(matrixPath, 'utf8')) : {};
  const framesFile = framesPath || join(after, 'frames.json');
  const frames = existsSync(framesFile) ? JSON.parse(readFileSync(framesFile, 'utf8')) : {};
  const expected = Array.isArray(matrix.cases) ? matrix.cases.map((c) => `${c.screen}__${c.state}__${c.appearance}`) : undefined;
  const r = await compareDirs(before, after, outDir, { expected });
  const states = JSON.parse(readFileSync(new URL('./states.json', import.meta.url), 'utf8'));
  const judged = slotJudge(frames, states);
  const md = renderReport(r, matrix, { slots: slotReport(frames), layout: judged.report });
  writeFileSync(join(outDir, 'report.md'), md);
  process.stdout.write(md);
  process.exit(enforce && judged.failures.length ? 1 : 0);
}
