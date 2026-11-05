import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

const source = path => readFileSync(new URL(`../../../Retrospect/Features/${path}`, import.meta.url), 'utf8');

test('4 and 8: returning to the mounted journal increments its look token', () => {
    assert.match(source('Journal/JournalPage/JournalPage.swift'),
        /onChange\(of: shellTab.isShown\)[\s\S]*?if shown[\s\S]*?activationToken \+= 1/);
});

test('5: both journal launcher aliases accept the mini preview', () => {
    const launcher = source('Journal/JournalScreens+Launcher.swift');
    for (const id of ['journal', 'JR-1']) {
        assert.ok(launcher.includes(`id: "${id}", states: JournalScenario.allCases.map(\\.rawValue) + ["briefMini"]`));
    }
});

test('5: the snapshot manifest includes the mini preview for both aliases', () => {
    const manifest = JSON.parse(readFileSync(new URL('../../../../scripts/snapshots/screens.json', import.meta.url), 'utf8'));
    for (const id of ['journal', 'JR-1']) {
        assert.ok(manifest.find(screen => screen.id === id)?.states.includes('briefMini'));
    }
});

test('drawer account foot explicitly activates the existing account action', () => {
    assert.match(source('Entries/Drawer/Components/DrawerFoot.swift'), /\.accessibilityAction \{ openAccount\(\) \}/);
});

test('2: text visibility and audio controls use separate gates', () => {
    const sheet = source('Entries/Brief/BriefSheet.swift');
    assert.match(sheet, /if model.showsWords/);
    assert.match(sheet, /if model.canControlPlayback \{\s*RScrubber[\s\S]*?RTransport/);
});

test('3: each drawer opening runs the reload on the mounted drawer', () => {
    assert.match(source('Journal/LiveJournalRoot.swift'),
        /\.task\(id: model.isDrawerOpen\) \{ await model.reloadDrawer\(\) \}/);
    assert.match(source('Journal/JournalRootModel.swift'),
        /func reloadDrawer\(\) async \{\s*guard isDrawerOpen else \{ return \}\s*await drawer.load\(\)/);
});
