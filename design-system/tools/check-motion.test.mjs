// node --test design-system/tools/check-motion.test.mjs
// P.motion-lint acceptance test: each rule has a failing and a passing snippet, the real tree
// scan is clean on main, and the allowlist counts equal a fresh scan (it can shrink, never grow).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { checkText, analyzeInteraction, scanTree, allowlistPath, interactionListPath, defaultTargets } from './check-motion.mjs';

const file = 'Retrospect/Retrospect/Features/Example/ExamplePage.swift';
const messages = (text, allowlist = {}) => checkText(file, text, allowlist).map((p) => p.message);
const fails = (text, part) => {
  const m = messages(text);
  assert.ok(m.length > 0, `expected a problem for:\n${text}`);
  if (part) assert.ok(m.some((s) => s.includes(part)), `expected "${part}" in ${JSON.stringify(m)}`);
};
const passes = (text) => assert.deepEqual(messages(text), []);

test('(a) .linear fails; RMotion token passes', () => {
  fails('    .animation(.linear(duration: 0.2), value: on)', 'RMotion');
  fails('    withAnimation(.linear) { on.toggle() }', 'RMotion');
  passes('    .animation(RMotion.settle, value: on)');
});

test('(b) .easeInOut / .easeIn / .easeOut fail', () => {
  fails('    .animation(.easeInOut(duration: 0.3), value: on)', 'RMotion');
  fails('    withAnimation(.easeIn) { on.toggle() }', 'RMotion');
  fails('    withAnimation(.easeOut(duration: 0.1)) { on.toggle() }', 'RMotion');
  passes('    withAnimation(RMotion.rise) { on.toggle() }');
});

test('(c) .animation(.default / withAnimation(.default fail', () => {
  fails('    .animation(.default, value: on)', 'RMotion');
  fails('    withAnimation(.default) { on.toggle() }', 'RMotion');
  passes('    .animation(RMotion.quick, value: on)');
  // .default elsewhere is not motion
  passes('    .accessibilityAction(.default, play)');
  passes('    NotificationCenter.default.addObserver(self)');
});

test('(d) withAnimation with no argument or an implicit Animation fails; token or identifier passes', () => {
  fails('    withAnimation { on.toggle() }', 'RMotion');
  fails('    withAnimation() { on.toggle() }', 'RMotion');
  fails('    withAnimation(.snappy) { on.toggle() }', 'RMotion');
  fails('    withAnimation(.spring(duration: 0.3)) { on.toggle() }', 'RMotion');
  // SwiftFormat may put the argument on the next line
  fails('    withAnimation(\n        .snappy\n    ) { on.toggle() }', 'RMotion');
  fails('    withAnimation(\n        .snappy,\n        completionCriteria: .removed\n    ) { on.toggle() }', 'RMotion');
  passes('    withAnimation(RMotion.rise) { on.toggle() }');
  passes('    withAnimation(\n        RMotion.rise\n    ) { on.toggle() }');
  passes('    withAnimation(animation) { on.toggle() }');
  passes('    withAnimation(nil) { on.toggle() }');
  passes('    withAnimation(reduceMotion ? RMotion.fade : RMotion.rise) { on.toggle() }');
});

test('(e) a bare .transition(.opacity) fails; a tokened or named transition passes', () => {
  fails('    .transition(.opacity)', 'cross-fade');
  fails('    tag.transition(.opacity)', 'cross-fade');
  fails('    .transition( .opacity )', 'cross-fade');
  passes('    .transition(.opacity.animation(RMotion.fade))');
  passes('    .transition(.rBlurReplace)');
  passes('    .transition(RMotion.blurReplace)');
  passes('    .transition(.opacity.combined(with: .move(edge: .bottom)))');
});

test('(e) the allowlist: at its count passes, above fails, below says "tighten"', () => {
  const two = '    .transition(.opacity)\n    .transition(.opacity)\n';
  const allow = { [file]: { opacityTransitions: 2, why: 'test' } };
  assert.deepEqual(messages(two, allow), []);
  const three = messages(two + '    .transition(.opacity)\n', allow);
  assert.ok(three.some((s) => s.includes('allowlist')), JSON.stringify(three));
  const one = messages('    .transition(.opacity)\n', allow);
  assert.ok(one.some((s) => s.includes('tighten')), JSON.stringify(one));
  const none = messages('    Text("hi")\n', allow);
  assert.ok(none.some((s) => s.includes('tighten')), JSON.stringify(none));
  // a file not on the list: every bare cross-fade fails
  assert.equal(messages(two).length, 2);
});

test('(f) UIScreen.main.bounds fails with the adaptive-layout fix', () => {
  fails('    let w = UIScreen.main.bounds.width', 'size classes');
  passes('    GeometryReader { proxy in Text("\\(proxy.size.width)") }');
  // an interpolation \( ... ) is code, in a plain or a multi-line string; the literal text is not
  fails('    let label = "\\(UIScreen.main.bounds.width)"', 'size classes');
  fails('    let s = """\n    w: \\(String(format: "%.0f", UIScreen.main.bounds.width))\n    """', 'size classes');
  passes('    Text("UIScreen.main.bounds \\(count) items")');
});

test('comments and strings containing the words do not count', () => {
  passes('    // withAnimation(.linear) is wrong here, see motion-system.md');
  passes('    /// `.transition(.opacity)` double-prints letters');
  passes('    Text("withAnimation(.easeInOut) and UIScreen.main.bounds") // .linear');
  passes('    let s = """\n    withAnimation { x }\n    .transition(.opacity)\n    """');
  // Swift block comments nest: only the outermost */ resumes scanning
  passes('    /* outer /* inner */\n    withAnimation { x }\n    .transition(.opacity)\n    */ let y = 1');
  fails('    /* outer /* inner */ */ withAnimation { x }', 'RMotion');
});

test('motion-ok: with a reason opts out; without a reason is itself a problem; literal-ok: also opts out', () => {
  passes('    .transition(.opacity) // motion-ok: camera-like fade, approved 2 Nov');
  passes('    withAnimation { on.toggle() } // literal-ok: lab only');
  fails('    .transition(.opacity) // motion-ok:', 'reason');
  fails('    .transition(.opacity) // motion-ok:   ', 'reason');
  // the opt-out is read from the real // comment only, not from a string literal
  fails('    Text("// motion-ok: demo").transition(.opacity)', 'cross-fade');
  fails('    Text("// literal-ok: demo").transition(.opacity)', 'cross-fade');
  passes('    Text("// motion-ok: demo").transition(.opacity) // motion-ok: real comment');
});

test('exempt and out-of-scope files are not scanned', () => {
  assert.deepEqual(checkText('Retrospect/Retrospect/DesignSystemV2/RMotionExtras.swift', 'withAnimation { x }', {}), []);
  assert.deepEqual(checkText('Retrospect/Retrospect/DesignSystemV2/RMotionLab.swift', '.transition(.opacity)', {}), []);
  assert.deepEqual(checkText('Retrospect/Retrospect/DesignSystemV2/Generated/Tokens.swift', '.linear', {}), []);
});

test('the real tree scans clean on main, and the allowlist equals a fresh scan', () => {
  const { problems, files, bareOpacity } = scanTree(defaultTargets);
  assert.ok(files.length > 50, `scanned only ${files.length} files`);
  assert.deepEqual(problems.map((p) => `${p.file}:${p.line}: ${p.message}`), []);
  const allowlist = JSON.parse(readFileSync(allowlistPath, 'utf8'));
  const fresh = Object.fromEntries(Object.entries(bareOpacity).filter(([, n]) => n > 0));
  const listed = Object.fromEntries(Object.entries(allowlist).map(([k, v]) => [k, v.opacityTransitions]));
  assert.deepEqual(listed, fresh, 'motion-allowlist.json must equal a fresh scan (it only shrinks)');
  for (const [, v] of Object.entries(allowlist)) assert.ok(v.why && v.why.length > 3, 'every allowlist entry needs a why');
});

test('(g) a bare hidden navigation bar and (h) a bottom slide-up fail unless the list allows them', () => {
  const f = 'Retrospect/Retrospect/Features/Example/ExamplePage.swift';
  const hidden = '    .toolbar(.hidden, for: .navigationBar)';
  const slide = '    .transition(reduceMotion ? .opacity : .move(edge: .bottom))';
  assert.equal(analyzeInteraction(f, hidden, {}).problems.length, 1);
  assert.equal(analyzeInteraction(f, slide, {}).problems.length, 1);
  assert.equal(analyzeInteraction(f, hidden, { [f]: { hiddenToolbars: 1 } }).problems.length, 0);
  // the list only shrinks: allowing more than there is fails, a second one fails
  assert.equal(analyzeInteraction(f, 'let x = 1', { [f]: { hiddenToolbars: 1 } }).problems.length, 1);
  assert.equal(analyzeInteraction(f, `${hidden}\n${hidden}`, { [f]: { hiddenToolbars: 1 } }).problems.length, 1);
  // a wrapped call is still found
  assert.equal(analyzeInteraction(f, '    .toolbar(\n        .hidden,\n        for: .navigationBar\n    )', {}).problems.length, 1);
  assert.equal(analyzeInteraction(f, '    .transition(.move(\n        edge: .bottom\n    ))', {}).problems.length, 1);
  // .rPushedPage(), comments, strings and the design system itself pass
  assert.equal(analyzeInteraction(f, '    .rPushedPage()', {}).problems.length, 0);
  assert.equal(analyzeInteraction(f, '    // .toolbar(.hidden, for: .navigationBar)', {}).problems.length, 0);
  assert.equal(analyzeInteraction('Retrospect/Retrospect/DesignSystemV2/RPushedPage.swift', hidden, {}).problems.length, 0);
});

test('the interaction list equals a fresh scan', () => {
  const { interaction } = scanTree(defaultTargets);
  const listed = JSON.parse(readFileSync(interactionListPath, 'utf8'));
  const fresh = {};
  for (const [f, c] of Object.entries(interaction)) {
    const e = {};
    if (c.hiddenToolbars) e.hiddenToolbars = c.hiddenToolbars;
    if (c.bottomSlides) e.bottomSlides = c.bottomSlides;
    if (Object.keys(e).length) fresh[f] = e;
  }
  const strip = Object.fromEntries(Object.entries(listed).map(([k, v]) => [k, { ...v, why: undefined }]));
  for (const v of Object.values(strip)) delete v.why;
  assert.deepEqual(strip, fresh);
});
