// node --test scripts/check-test-signin-debug-only.test.mjs
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import test from 'node:test';
import { readFileSync } from 'node:fs';
import { DEBUG_ONLY_FILES, debugOnlyLines, projectProblems, scanApp, scanProject, scanSource, wholeFileProblems } from './check-test-signin-debug-only.mjs';

const WRAPPED = '// header\n#if DEBUG\nimport Foundation\nenum TestSignIn { static let flag = "-TestSignIn" }\n#endif\n';

function tree(files) {
  const root = mkdtempSync(join(tmpdir(), 'test-signin-check-'));
  for (const rel of DEBUG_ONLY_FILES) if (!(rel in files)) files[rel] = WRAPPED;
  for (const [rel, text] of Object.entries(files)) {
    if (text === null) continue;
    mkdirSync(dirname(join(root, rel)), { recursive: true });
    writeFileSync(join(root, rel), text);
  }
  return root;
}

function problems(files) {
  const root = tree(files);
  try {
    return scanSource(root);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

test('the real tree is clean', () => {
  assert.deepEqual(scanSource('Retrospect/Retrospect'), []);
});

test('wholly wrapped debug-only files and a wrapped call site are clean', () => {
  assert.deepEqual(problems({ 'Features/Root.swift': 'struct Root {\n    #if DEBUG\n    func go() { Session.TestSignIn.run() }\n    #endif\n}\n' }), []);
});

test('a debug-only file with code after #endif, before #if, or with no #if at all fails', () => {
  assert.equal(wholeFileProblems('a.swift', `${WRAPPED}let leaked = 1\n`).length, 1);
  assert.equal(wholeFileProblems('a.swift', `import Foundation\n${WRAPPED}`).length, 1);
  assert.ok(wholeFileProblems('a.swift', 'enum TestSignIn {}\n').length >= 1);
});

test('an #else branch is Release code: it fails in a debug-only file and at a call site', () => {
  assert.equal(wholeFileProblems('a.swift', '#if DEBUG\nlet a = 1\n#else\nlet b = 2\n#endif\n').length, 1);
  const found = problems({ 'Features/Root.swift': '#if DEBUG\nlet a = 1\n#else\nlet b = Session.TestSignIn.flag\n#endif\n' });
  assert.deepEqual(found, ['Features/Root.swift:4: mentions the test sign-in outside #if DEBUG']);
});

test('only exactly #if DEBUG counts: !DEBUG, DEBUG || X and another flag do not', () => {
  for (const condition of ['!DEBUG', 'DEBUG || BETA', 'canImport(UIKit)', 'RELEASE']) {
    const found = problems({ 'Features/Root.swift': `#if ${condition}\nlet a = "RETRO_TEST_SIGNIN_SECRET"\n#endif\n` });
    assert.equal(found.length, 1, condition);
  }
});

test('a nested #if inside #if DEBUG stays debug-only, both branches; leaving the outer block ends it', () => {
  const text = '#if DEBUG\n#if targetEnvironment(simulator)\nlet a = 1\n#else\nlet b = 2\n#endif\nlet c = 3\n#endif\nlet d = 4\n';
  const flags = debugOnlyLines(text).filter((entry) => !entry.directive && entry.line.trim()).map((entry) => entry.debugOnly);
  assert.deepEqual(flags, [true, true, true, false]);
});

test('a mention outside #if DEBUG fails: a call, an environment name, the path', () => {
  for (const line of ['Session.TestSignIn.run()', 'let name = "RETRO_TEST_SIGNIN"', 'let path = "/v2/auth/test"']) {
    assert.equal(problems({ 'Platform/Other.swift': `${line}\n` }).length, 1, line);
  }
});

test('a comment that mentions it is fine', () => {
  assert.deepEqual(problems({ 'Platform/Other.swift': '// see Session.TestSignIn (debug only)\n/* RETRO_TEST_SIGNIN */\nlet a = 1\n' }), []);
});

test('a missing debug-only file fails loudly: the check would prove nothing', () => {
  const found = problems({ [DEBUG_ONLY_FILES[0]]: null });
  assert.equal(found.length, 1);
  assert.match(found[0], /missing/);
});

test('a built app: clean when no marker is in any file; fails on a marker in UTF-8 or UTF-16, in the binary or a resource', () => {
  const app = mkdtempSync(join(tmpdir(), 'Retrospect-app-'));
  try {
    writeFileSync(join(app, 'Retrospect'), Buffer.concat([Buffer.from([0xcf, 0xfa, 0xed, 0xfe]), Buffer.from('ordinary strings /v2/auth/apple')]));
    assert.deepEqual(scanApp(app).problems, []);
    writeFileSync(join(app, 'Retrospect'), Buffer.from('xx RETRO_TEST_SIGNIN_SECRET xx'));
    assert.equal(scanApp(app).problems.length, 1);
    writeFileSync(join(app, 'Retrospect'), Buffer.from('/v2/auth/test', 'utf16le'));
    assert.equal(scanApp(app).problems.length, 1);
    writeFileSync(join(app, 'Retrospect'), Buffer.from('fine'));
    mkdirSync(join(app, 'Frameworks'));
    writeFileSync(join(app, 'Frameworks', 'x.dylib'), Buffer.from('-TestSignIn'));
    assert.equal(scanApp(app).problems.length, 1);
  } finally {
    rmSync(app, { recursive: true, force: true });
  }
});

test('a built app that is missing or empty fails loudly', () => {
  assert.throws(() => scanApp('/nonexistent/Retrospect.app'));
  const empty = mkdtempSync(join(tmpdir(), 'Empty-app-'));
  try {
    assert.throws(() => scanApp(empty));
  } finally {
    rmSync(empty, { recursive: true, force: true });
  }
});

// ---- f065: the project check fails closed ----

const configuration = (name, settings, extra = '') => `\t\t1 /* ${name} */ = {\n\t\t\tisa = XCBuildConfiguration;\n${extra}\t\t\tbuildSettings = {\n${settings}\n\t\t\t};\n\t\t\tname = ${name};\n\t\t};\n`;
const DEBUG_OK = configuration('Debug', '\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG $(inherited)";');
const scheme = (archive) => `<Scheme>\n   <ArchiveAction\n      buildConfiguration = "${archive}"\n      revealArchiveInOrganizer = "YES">\n   </ArchiveAction>\n</Scheme>\n`;

function projectTree({ pbxproj, schemes = { 'App.xcscheme': scheme('Release') }, xcconfigs = [] }) {
  const root = mkdtempSync(join(tmpdir(), 'test-signin-project-'));
  const project = join(root, 'App.xcodeproj');
  mkdirSync(join(project, 'xcshareddata', 'xcschemes'), { recursive: true });
  writeFileSync(join(project, 'project.pbxproj'), pbxproj);
  for (const [name, text] of Object.entries(schemes)) writeFileSync(join(project, 'xcshareddata', 'xcschemes', name), text);
  for (const rel of xcconfigs) {
    mkdirSync(dirname(join(root, rel)), { recursive: true });
    writeFileSync(join(root, rel), 'SWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG\n');
  }
  return { root, project };
}

function scanned(options) {
  const { root, project } = projectTree(options);
  try {
    return scanProject(project, root);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

test('the real project: DEBUG for Swift in Debug configurations only, every configuration read, no xcconfig, every scheme archives Release', () => {
  assert.deepEqual(scanProject('Retrospect/Retrospect.xcodeproj', 'Retrospect'), []);
});

test('a Release (or any other non-Debug) configuration that defines DEBUG fails; Debug may', () => {
  assert.deepEqual(projectProblems(DEBUG_OK + configuration('Release', '\t\t\t\tSWIFT_COMPILATION_MODE = wholemodule;')), []);
  assert.equal(projectProblems(DEBUG_OK + configuration('Release', '\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG $(inherited)";')).length, 1);
  assert.equal(projectProblems(DEBUG_OK + configuration('Beta', '\t\t\t\tOTHER_SWIFT_FLAGS = "-D DEBUG";')).length, 1);
  assert.equal(projectProblems(DEBUG_OK + configuration('Release', '\t\t\t\tOTHER_SWIFT_FLAGS = "-DDEBUG_MENU";')).length, 0, 'another flag is not DEBUG');
  assert.equal(projectProblems('nothing here').length, 1, 'an unreadable project proves nothing');
});

test('a per-SDK (or any other conditional) setting that defines DEBUG in Release fails', () => {
  for (const key of ['"SWIFT_ACTIVE_COMPILATION_CONDITIONS[sdk=iphoneos*]"', '"SWIFT_ACTIVE_COMPILATION_CONDITIONS[config=Release][sdk=*]"', '"SWIFT_ACTIVE_COMPILATION_CONDITIONS[arch=arm64]"']) {
    assert.equal(projectProblems(DEBUG_OK + configuration('Release', `\t\t\t\t${key} = DEBUG;`)).length, 1, key);
  }
});

test('-D DEBUG in OTHER_SWIFT_FLAGS fails however it is written: a list, split lines, quoted, glued, per-SDK', () => {
  const forms = [
    'OTHER_SWIFT_FLAGS = ("-D", DEBUG);',
    'OTHER_SWIFT_FLAGS = (\n\t\t\t\t\t"-D",\n\t\t\t\t\tDEBUG,\n\t\t\t\t);',
    'OTHER_SWIFT_FLAGS = ("$(inherited)", "-DDEBUG");',
    'OTHER_SWIFT_FLAGS = "$(inherited) -D \\"DEBUG\\"";',
    '"OTHER_SWIFT_FLAGS[sdk=iphoneos*]" = "-D DEBUG";',
    'OTHER_SWIFT_FLAGS = "-Xfrontend -D -Xfrontend DEBUG";',
  ];
  for (const form of forms) assert.equal(projectProblems(DEBUG_OK + configuration('Release', `\t\t\t\t${form}`)).length, 1, form);
  for (const fine of ['OTHER_SWIFT_FLAGS = ("-D", DEBUG_MENU);', 'OTHER_SWIFT_FLAGS = "-D NDEBUG";', 'OTHER_SWIFT_FLAGS = "-DRELEASE";']) {
    assert.equal(projectProblems(DEBUG_OK + configuration('Release', `\t\t\t\t${fine}`)).length, 0, fine);
  }
});

test('a configuration name with a dot, brackets or spaces is still read, never skipped', () => {
  for (const name of ['Release.Beta', '"Release (Beta)"', '"App Store"', 'Release-QA']) {
    const found = projectProblems(DEBUG_OK + configuration(name, '\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;'));
    assert.equal(found.length, 1, name);
  }
  // a name that only looks like Debug is not Debug
  assert.equal(projectProblems(DEBUG_OK + configuration('"Debug (Store)"', '\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;')).length, 1);
});

test('fails closed: a configuration the reader could not parse is a problem, not a pass', () => {
  const unreadable = '\t\t2 /* Release */ = {\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = { SWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG; }; name = Release; };\n';
  const found = projectProblems(DEBUG_OK + unreadable);
  assert.equal(found.length >= 1, true);
  assert.match(found.join('\n'), /read 1 of 2|could not be read|DEBUG/);
});

test('an xcconfig is refused: by reference in the project, or as a file anywhere beside it', () => {
  const based = configuration('Release', '\t\t\t\tSWIFT_COMPILATION_MODE = wholemodule;', '\t\t\tbaseConfigurationReference = ABC /* Release.xcconfig */;\n');
  assert.equal(projectProblems(DEBUG_OK + based).length, 1);
  const withFile = scanned({ pbxproj: DEBUG_OK + configuration('Release', '\t\t\t\tA = B;'), xcconfigs: ['Config/Release.xcconfig'] });
  assert.equal(withFile.length, 1);
  assert.match(withFile[0], /xcconfig/);
});

test('every shared scheme must archive with Release; none readable is a problem too', () => {
  const pbxproj = DEBUG_OK + configuration('Release', '\t\t\t\tA = B;');
  assert.deepEqual(scanned({ pbxproj }), []);
  const debugArchive = scanned({ pbxproj, schemes: { 'App.xcscheme': scheme('Release'), 'Beta.xcscheme': scheme('Debug') } });
  assert.equal(debugArchive.length, 1);
  assert.match(debugArchive[0], /Beta\.xcscheme/);
  assert.equal(scanned({ pbxproj, schemes: { 'App.xcscheme': '<Scheme></Scheme>\n' } }).length, 1, 'a scheme with no archive action');
  assert.equal(scanned({ pbxproj, schemes: {} }).length, 1, 'no shared scheme at all');
});

test('a line that says #if DEBUG inside a multi-line string is text, not a compiler directive', () => {
  const text = 'let help = """\n#if DEBUG\n"""\nlet leaked = Session.TestSignIn.flag\n';
  const flags = debugOnlyLines(text).filter((entry) => entry.line.includes('leaked')).map((entry) => entry.debugOnly);
  assert.deepEqual(flags, [false]);
  assert.equal(wholeFileProblems('a.swift', `#if DEBUG\nlet a = """\n#endif\n"""\nlet b = 1\n#endif\n`).length, 0, 'an #endif inside a string does not end the block');
});

test('N50: a Demo configuration may define DEBUG only while it builds the Retro Demo, never Retrospect', () => {
  const demoDebug = configuration('Demo', '\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG $(inherited) RETRO_DEMO";');
  const demoApp = (id) => configuration('Demo', `\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = ${id};`);
  // the demo's own app, extensions and test bundles: allowed
  assert.deepEqual(projectProblems(DEBUG_OK + demoDebug + demoApp('com.shauryanarang.RetroDemo') + demoApp('com.shauryanarang.RetroDemo.widgets')
    + demoApp('com.shauryanarang.retrospect.2026a1b7.tests')), []);
  // Retrospect's ID (or any other app's) under Demo: fails
  assert.equal(projectProblems(DEBUG_OK + demoDebug + demoApp('com.shauryanarang.RetroDemo') + demoApp('com.shauryanarang.Retrospect')).length, 1);
  assert.equal(projectProblems(DEBUG_OK + demoDebug + demoApp('com.shauryanarang.RetroDemoX')).length, 2, 'a look-alike prefix is not the demo');
  // no target builds the demo: fails
  assert.equal(projectProblems(DEBUG_OK + demoDebug).length, 1);
  // only the exact name Demo
  assert.equal(projectProblems(DEBUG_OK + configuration('"Demo Store"', '\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;') + demoApp('com.shauryanarang.RetroDemo')).length, 1);
});

test('N50: a scheme that archives with Demo still fails', () => {
  const pbxproj = DEBUG_OK + configuration('Release', '\t\t\t\tSWIFT_COMPILATION_MODE = wholemodule;');
  assert.equal(scanned({ pbxproj, schemes: { 'Retro Demo.xcscheme': scheme('Demo') } }).length, 1);
});
