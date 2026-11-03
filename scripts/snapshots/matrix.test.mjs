// node --test scripts/snapshots/matrix.test.mjs   (Linux CI, no simulator)
// P.snapshots.a acceptance: a Features/Journal change selects Journal screens only; a DesignSystemV2
// change selects the smoke set; 20 touched screens are cut to 12 with the cut named; every state in
// screens.json resolves through states.json or is listed as uncategorised.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { buildMatrix, smokeSet, canonicalStates, classify, loadConfig, CAP } from './matrix.mjs';

const dir = new URL('./', import.meta.url).pathname;
const real = loadConfig(dir);

const fake = {
  screens: [
    { id: 'A-1', group: 'alpha', states: ['loading', 'full', 'offline'] },
    { id: 'A-2', group: 'alpha', states: ['rest', 'weird'] },
    { id: 'B-1', group: 'beta', states: ['full', 'error.network', 'dayOne'] },
    { id: 'C-1', group: 'gamma', states: ['rest'] },
  ],
  folders: { 'Features/Alpha': ['alpha'], 'Features/Beta': ['beta'], 'Features/Gamma': ['gamma'] },
  states: { canonical: { loading: ['loading'], content: ['full', 'rest'], empty: ['empty', 'dayOne'], offline: ['offline'], error: ['error.network', 'error'] }, perScreen: {} },
};

test('a Features/Journal change selects the Journal screens only, light and dark', () => {
  const m = buildMatrix(['Retrospect/Retrospect/Features/Journal/JournalPage/JournalPage.swift'], real);
  assert.ok(m.screens.length > 0);
  const journalGroups = real.folders['Features/Journal'];
  for (const s of m.screens) assert.ok(journalGroups.includes(real.screens.find((x) => x.id === s).group), `${s} is not a Journal screen`);
  assert.ok(m.screens.includes('JR-1'));
  assert.ok(!m.screens.includes('PI0'));
  const appearances = new Set(m.cases.map((c) => c.appearance));
  assert.deepEqual([...appearances].sort(), ['dark', 'light']);
  for (const c of m.cases) assert.ok(c.screen && c.state && c.appearance);
  assert.equal(m.cut.length, 0);
});

test('a DesignSystemV2 (or Platform) change selects the smoke set: the first screen of each group', () => {
  const m = buildMatrix(['Retrospect/Retrospect/DesignSystemV2/Components/RSkeleton.swift'], real);
  // the smoke set is the floor: one screen per group (15 today, over CAP) and never cut
  assert.deepEqual(m.screens, smokeSet(real.screens));
  assert.equal(m.cut.length, 0);
  const p = buildMatrix(['Retrospect/Retrospect/Platform/Backend/Client.swift'], real);
  assert.deepEqual(p.screens, m.screens);
  assert.ok(m.reason.includes('smoke'));
});

test('a change outside the app selects nothing', () => {
  const m = buildMatrix(['backend/src/index.ts', 'docs/x.md'], real);
  assert.deepEqual(m.cases, []);
  assert.deepEqual(m.screens, []);
});

test('any other app-target path (assets, fonts, the app file) and the snapshot config select the smoke set', () => {
  for (const f of ['Retrospect/Retrospect/Assets.xcassets/Colors/x.colorset/Contents.json', 'Retrospect/Retrospect/RetrospectApp.swift', 'scripts/snapshots/states.json']) {
    const m = buildMatrix([f], real);
    assert.deepEqual(m.screens, smokeSet(real.screens), f);
  }
});

test('20 touched screens are cut to 12, touched files first, and the cut is named', () => {
  const screens = Array.from({ length: 20 }, (_, i) => ({ id: `S-${i}`, group: `g${i}`, states: ['full'] }));
  const folders = Object.fromEntries(screens.map((s) => [`Features/F${s.group}`, [s.group]]));
  const cfg = { screens, folders, states: fake.states };
  const changed = screens.map((s) => `Retrospect/Retrospect/Features/F${s.group}/Page.swift`);
  const m = buildMatrix(changed, cfg);
  assert.equal(m.screens.length, 12);
  assert.equal(m.cut.length, 8);
  assert.deepEqual(m.cut, screens.slice(12).map((s) => s.id));
  assert.ok(m.reason.includes('20 touched screens, 8 cut (cap 12'), m.reason);
  // with the smoke set on, the floor is the smoke set's size: 20 touched + 20-group smoke set cut to 20, the touched ones
  const s = buildMatrix([...changed, 'Retrospect/Retrospect/DesignSystemV2/x.swift'], cfg);
  assert.equal(s.screens.length, 20);
  assert.deepEqual(s.screens, screens.map((x) => x.id));
  // the smoke set brought every touched screen back: nothing is cut, so the reason does not say cut
  assert.equal(s.cut.length, 0);
  assert.ok(!s.reason.includes('cut'), s.reason);
  // touched first: a Features change plus a DesignSystemV2 change puts the touched screens before the smoke set
  const n = buildMatrix(['Retrospect/Retrospect/Features/Beta/x.swift', 'Retrospect/Retrospect/DesignSystemV2/x.swift'], fake);
  assert.equal(n.screens[0], 'B-1');
});

test('a smoke run touching more than CAP non-smoke screens still includes every smoke screen', () => {
  // 20 groups of two screens, every group touched: 40 touched screens are cut to CAP (first 6 groups, both screens),
  // then the whole smoke set (the 20 first screens) is added after them; the touched screens never crowd it out
  const screens = Array.from({ length: 20 }, (_, i) => [
    { id: `F-${i}`, group: `g${i}`, states: ['full'] },
    { id: `T-${i}`, group: `g${i}`, states: ['full'] },
  ]).flat();
  const folders = Object.fromEntries(Array.from({ length: 20 }, (_, i) => [`Features/Fg${i}`, [`g${i}`]]));
  const cfg = { screens, folders, states: fake.states, smoke: true };
  const changed = Array.from({ length: 20 }, (_, i) => `Retrospect/Retrospect/Features/Fg${i}/Page.swift`);
  const m = buildMatrix(changed, cfg);
  for (const id of smokeSet(screens)) assert.ok(m.screens.includes(id), `${id} (smoke) was cut`);
  assert.deepEqual(m.screens.slice(0, CAP), screens.slice(0, CAP).map((s) => s.id));
  assert.equal(m.screens.length, CAP + 20 - CAP / 2);
  // the cut is what is really not shot: the T-6..T-19 second screens; F-6..F-19 were past the cap but the smoke
  // set brings them back, so they are selected, never also cut
  assert.deepEqual(m.cut, Array.from({ length: 20 - CAP / 2 }, (_, i) => `T-${i + CAP / 2}`));
  for (const id of m.cut) assert.ok(!m.screens.includes(id), `${id} is both cut and selected`);
  // the reason reports the final cut count (14), not the 28 past the cap before the smoke set brought 14 back
  assert.ok(m.reason.includes(`40 touched screens, ${20 - CAP / 2} cut (cap ${CAP}`), m.reason);
  assert.ok(m.reason.includes('smoke set kept'), m.reason);
  assert.ok(m.reason.includes('smoke'));
});

test('each screen is shot in every canonical state it has; the ones it lacks are "missing"', () => {
  const m = buildMatrix(['Retrospect/Retrospect/Features/Alpha/x.swift'], fake);
  const a1 = m.cases.filter((c) => c.screen === 'A-1' && c.appearance === 'light').map((c) => c.state).sort();
  assert.deepEqual(a1, ['full', 'loading', 'offline']);
  assert.deepEqual(m.missing['A-1'].sort(), ['empty', 'error']);
  assert.deepEqual(m.missing['A-2'].sort(), ['empty', 'error', 'loading', 'offline']);
  assert.deepEqual(m.uncategorised['A-2'], ['weird']);
  assert.equal(m.cases.length, (3 + 1) * 2);
});

test('per-screen state words extend the canonical map', () => {
  const cfg = { ...fake, states: { ...fake.states, perScreen: { 'A-2': { content: ['weird'] } } } };
  const m = buildMatrix(['Retrospect/Retrospect/Features/Alpha/x.swift'], cfg);
  assert.deepEqual(canonicalStates(cfg.screens[1], cfg.states), { content: ['rest', 'weird'] });
  assert.equal(m.uncategorised['A-2'], undefined);
});

test('the real manifest: every group has a folder, and every state resolves or is listed as uncategorised', () => {
  const groups = new Set(real.screens.map((s) => s.group));
  const covered = new Set(Object.values(real.folders).flat());
  for (const g of groups) assert.ok(covered.has(g), `group "${g}" has no Features folder in folders.json`);
  for (const g of covered) assert.ok(groups.has(g), `folders.json names a group that is not registered: "${g}"`);
  const canonicalWords = new Set(Object.values(real.states.canonical).flat());
  for (const s of real.screens) {
    const per = Object.values(real.states.perScreen[s.id] || {}).flat();
    const c = classify(s, real.states);
    for (const st of s.states) {
      const resolved = canonicalWords.has(st) || per.includes(st);
      assert.ok(resolved !== c.uncategorised.includes(st), `${s.id} ${st}: resolved=${resolved} uncategorised=${c.uncategorised.includes(st)}`);
    }
    assert.ok(Object.keys(c.by).length > 0, `${s.id} has no canonical state at all: add a perScreen entry to states.json`);
  }
  assert.ok(real.screens.length >= 36, `manifest lists ${real.screens.length} screens`);
  assert.deepEqual(JSON.parse(readFileSync(`${dir}screens.json`, 'utf8')), real.screens);
});
