// node scripts/snapshots/matrix.mjs <base> <head> [--smoke] [--out matrix.json]
// P.snapshots.a: which screens a PR touched, from `git diff --name-only <base>...<head>` (three-dot: the PR's own
// files from the merge base; base is main's tip when the workflow runs, which may have moved).
//   a changed Features/<Folder>/...        selects the folder's groups' screens (folders.json)
//   any other change in the app target (DesignSystemV2/, Platform/, Assets, Fonts, Views, ..., or a Features
//   folder with no group of its own) or under scripts/snapshots/ selects the smoke set: the first screen of each group
//   --smoke                                 always adds the smoke set (the push-to-main baseline run)
// More than CAP (12) screens are cut to CAP (or to the smoke set's size when it is selected, so the smoke
// set is never cut), touched files first; the cut is named in the report.
// Each screen is shot in every canonical state it has (states.json), light and dark; a canonical
// state it lacks is listed as "missing" (information; P.state-coverage turns it into a rule).
// Output: JSON { cases: [{ screen, state, appearance }], screens, cut, missing, uncategorised, reason }.
import { readFileSync, writeFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

export const CAP = 12;
export const APPEARANCES = ['light', 'dark'];
export const CANONICAL = ['loading', 'content', 'empty', 'offline', 'error'];
const APP = 'Retrospect/Retrospect/';

export const loadConfig = (dir) => ({
  screens: JSON.parse(readFileSync(`${dir}screens.json`, 'utf8')),
  folders: JSON.parse(readFileSync(`${dir}folders.json`, 'utf8')),
  states: JSON.parse(readFileSync(`${dir}states.json`, 'utf8')),
});

/// The first screen of each group, in manifest (registry) order.
export const smokeSet = (screens) => {
  const seen = new Set();
  const out = [];
  for (const s of screens) {
    if (seen.has(s.group)) continue;
    seen.add(s.group);
    out.push(s.id);
  }
  return out;
};

/// { canonical: [its state words present on this screen] }, canonical keys only when non-empty.
export const canonicalStates = (screen, states) => {
  const per = states.perScreen?.[screen.id] || {};
  const out = {};
  for (const c of CANONICAL) {
    const words = [...(states.canonical[c] || []), ...(per[c] || [])];
    const have = screen.states.filter((s) => words.includes(s));
    if (have.length) out[c] = have;
  }
  return out;
};

export const classify = (screen, states) => {
  const by = canonicalStates(screen, states);
  const resolved = new Set(Object.values(by).flat());
  return {
    by,
    missing: CANONICAL.filter((c) => !by[c]),
    uncategorised: screen.states.filter((s) => !resolved.has(s)),
  };
};

export const buildMatrix = (changedFiles, cfg, cap = CAP) => {
  const { screens, folders, states } = cfg;
  const byId = new Map(screens.map((s) => [s.id, s]));
  const touchedGroups = new Set();
  let smoke = false;
  const reasons = [];
  for (const f of changedFiles) {
    if (!f.startsWith(APP)) continue;
    const rel = f.slice(APP.length);
    const m = /^(Features\/[^/]+)\//.exec(rel);
    if (m && folders[m[1]]?.length) {
      for (const g of folders[m[1]]) touchedGroups.add(g);
      reasons.push(`${m[1]} touched`);
    } else {
      // DesignSystemV2/, Platform/, a Features folder with no group of its own, and anything else in the
      // app target (Assets.xcassets, Fonts, Views, State, Services, shaders, ...) can move pixels on any screen
      smoke = true;
    }
  }
  // the snapshot configuration itself (states.json, the UI test's inputs) changes what is shot: re-shoot the smoke set
  if (changedFiles.some((f) => f.startsWith('scripts/snapshots/'))) smoke = true;
  if (cfg.smoke) smoke = true;
  const touched = [];
  for (const s of screens) if (touchedGroups.has(s.group)) touched.push(s.id);
  // the cap bounds the touched screens only (the exceptional case of many touched folders); the smoke set
  // (one screen per group, 15 today) is the floor, added whole after the cap so touched screens never crowd it out
  const selected = touched.slice(0, cap);
  if (smoke) {
    reasons.push('shared code touched: smoke set (first screen of each group)');
    for (const id of smokeSet(screens)) if (!selected.includes(id)) selected.push(id);
  }
  // a touched screen past the cap that the smoke set brings back is shot, so it is not cut: the two lists never overlap
  const cut = touched.filter((id) => !selected.includes(id));
  // the reason reports the final cut (after the smoke set brought back what it could), not the raw overflow past the cap
  if (cut.length) reasons.push(`${touched.length} touched screens, ${cut.length} cut (cap ${cap}, touched files first${smoke ? ', smoke set kept' : ''})`);
  const cases = [];
  const missing = {};
  const uncategorised = {};
  for (const id of selected) {
    const screen = byId.get(id);
    const c = classify(screen, states);
    if (c.missing.length) missing[id] = c.missing;
    if (c.uncategorised.length) uncategorised[id] = c.uncategorised;
    for (const [, words] of Object.entries(c.by)) {
      for (const state of words) for (const appearance of APPEARANCES) cases.push({ screen: id, state, appearance });
    }
  }
  return { cases, screens: selected, cut, missing, uncategorised, reason: [...new Set(reasons)].join('; ') || 'no app change' };
};

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  const args = process.argv.slice(2);
  const outIdx = args.indexOf('--out');
  const out = outIdx >= 0 ? args.splice(outIdx, 2)[1] : null;
  const smoke = args.includes('--smoke');
  const [base, head] = args.filter((a) => !a.startsWith('--'));
  if (!base || !head) {
    console.error('usage: matrix.mjs <base> <head> [--smoke] [--out matrix.json]');
    process.exit(2);
  }
  const changed = execFileSync('git', ['diff', '--name-only', `${base}...${head}`], { encoding: 'utf8' }).split('\n').filter(Boolean);
  const cfg = { ...loadConfig(new URL('./', import.meta.url).pathname), smoke };
  const matrix = buildMatrix(changed, cfg);
  const json = JSON.stringify(matrix, null, 2) + '\n';
  if (out) writeFileSync(out, json); else process.stdout.write(json);
  console.error(`matrix: ${matrix.screens.length} screens, ${matrix.cases.length} cases (${matrix.reason})`);
}
