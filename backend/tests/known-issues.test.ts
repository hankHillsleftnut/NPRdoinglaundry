/**
 * P.flake acceptance, backend side: a T1 test (sessions, account, entries, onboarding doors, diagnostics,
 * corrections, conversation, and any test named for an outbox, double send, idempotency, session, deletion or
 * forget path) is never silenced. The T1 globs and name patterns come from the one list,
 * Retrospect/RetrospectTests/known-issues.json (t1Areas), the same list the app's KnownIssuesTests.swift and
 * pipeline/tools/flake.py read.
 */
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, sep } from 'node:path';
import test from 'node:test';

const TESTS = __dirname;
const LIST = join(TESTS, '..', '..', 'Retrospect', 'RetrospectTests', 'known-issues.json');
const DOOR_SUITE = 'support/door-suite.ts';

type Area = { repo?: string; glob?: string; names?: string };
type Issue = { test: string; file: string; repo?: string; tier: string; action: string; fixBite: string };
type List = { t1Areas: Area[]; openFixBites: string[]; issues: Issue[] };

function globToRegExp(glob: string): RegExp {
  let out = '^';
  for (let i = 0; i < glob.length; i++) {
    const c = glob.charAt(i); // charAt: a string, never undefined (noUncheckedIndexedAccess)
    if (c === '*' && glob.charAt(i + 1) === '*') { out += '.*'; i++; }
    else if (c === '*') out += '[^/]*';
    else if (c === '?') out += '[^/]';
    else out += c.replace(/[.+^${}()|[\]\\]/g, '\\$&');
  }
  return new RegExp(out + '$');
}

function loadList(): List {
  return JSON.parse(readFileSync(LIST, 'utf8')) as List;
}

function backendGlobs(list: List): RegExp[] {
  return list.t1Areas.filter((a) => a.repo === 'backend' && a.glob).map((a) => globToRegExp(a.glob as string));
}

/** The T1 name patterns; JavaScript rejects a leading `(?i)` (Swift and Python accept it), so it becomes the flag. */
function namePatterns(list: List): RegExp[] {
  return list.t1Areas
    .filter((a) => a.names)
    .map((a) => {
      const p = a.names as string;
      return new RegExp(p.replace(/^\(\?i\)/, ''), /^\(\?i\)/.test(p) ? 'i' : '');
    });
}

/** T1 by path: under a backend T1 glob, or a path that matches a T1 name pattern. */
function isT1File(list: List, rel: string): boolean {
  return backendGlobs(list).some((g) => g.test(rel)) || namePatterns(list).some((n) => n.test(rel));
}

/** T1 by name: a test whose name matches a T1 name pattern, wherever it lives. */
function isT1Name(list: List, name: string): boolean {
  return namePatterns(list).some((n) => n.test(name));
}

/** `tests/<path>` for every test file under `root`, nested folders included (npm test runs those too). */
function allTestFiles(root: string = TESTS): string[] {
  return readdirSync(root, { recursive: true, encoding: 'utf8' })
    .filter((f) => f.endsWith('.test.ts'))
    .map((f) => `tests/${f.split(sep).join('/')}`)
    .sort();
}

/** `tests/<name>` for every test file under backend/tests that is T1 by path. */
function t1Files(list: List): string[] {
  return allTestFiles().filter((p) => isT1File(list, p));
}

function read(rel: string): string {
  return readFileSync(join(TESTS, '..', rel), 'utf8');
}

// the silencers node:test offers; `'a.only'` inside a string is not one, so the call shapes are matched:
// `test.skip(`, the context's `t.skip()` / `ctx.todo()` inside a body (any receiver), the bare imported
// `skip(` / `todo(` / `only(` helpers, and a `skip` / `todo` / `only` key anywhere in an options object
const SILENCERS: [string, RegExp][] = [
  ['<x>.skip(', /(?:^|[^\w'"`.$])\w+\.skip\(/m],
  ['<x>.todo(', /(?:^|[^\w'"`.$])\w+\.todo\(/m],
  ['<x>.only(', /(?:^|[^\w'"`.$])\w+\.only\(/m],
  ['skip(', /(?:^|[^\w'"`.$])skip\(/m],
  ['todo(', /(?:^|[^\w'"`.$])todo\(/m],
  ['only(', /(?:^|[^\w'"`.$])only\(/m],
  ['skip option', /[{,]\s*['"`]?skip['"`]?\s*[:,}]/],
  ['todo option', /[{,]\s*['"`]?todo['"`]?\s*[:,}]/],
  ['only option', /[{,]\s*['"`]?only['"`]?\s*[:,}]/],
];

/** Silencers on the file as a whole: a describe/suite modifier takes every test inside with it. */
const BLOCK_SILENCERS: [string, RegExp][] = [
  ['describe/suite.skip(', /(?:^|[^\w'"`.$])(?:describe|suite)\.skip\(/m],
  ['describe/suite.todo(', /(?:^|[^\w'"`.$])(?:describe|suite)\.todo\(/m],
  ['describe/suite.only(', /(?:^|[^\w'"`.$])(?:describe|suite)\.only\(/m],
];

/**
 * node:test's modifiers taken as a value instead of called: `const tt = test.skip`, `test.skip.bind(test)`,
 * `test['skip']`. A test run through such an alias is not parsed as a test at all, so these are refused in every
 * backend test file, T1 or not (no test file uses them). Destructuring and other indirections are out of reach of a
 * source scan; the runtime proof that every T1 test ran is follow-up P.flake.ran.
 */
const VALUE_SILENCERS: [string, RegExp][] = [
  ['<x>.skip/todo/only as a value', /(?:^|[^\w'"`.$])\w+\.(?:skip|todo|only)\b(?!\s*\()/m],
  ["<x>['skip'/'todo'/'only']", /(?:^|[^\w'"`.$])\w+\s*\[\s*['"`](?:skip|todo|only)['"`]\s*\]/m],
];

type ParsedTest = {
  kind: string;
  name: string;
  modifier: string | undefined;
  /** The options argument's source text: an object literal `{ … }` (balanced), or a bare identifier. */
  options: string;
  body: string;
};

/** The index just past the `}` that closes the `{` at `open`, with strings and template literals kept whole; -1 when unbalanced. */
function closingBrace(text: string, open: number): number {
  let depth = 0;
  let quote: string | null = null;
  for (let i = open; i < text.length; i++) {
    const c = text.charAt(i);
    if (quote) {
      if (c === '\\') i++;
      else if (c === quote) quote = null;
    } else if (c === "'" || c === '"' || c === '`') quote = c;
    else if (c === '{') depth++;
    else if (c === '}') {
      depth--;
      if (depth === 0) return i + 1;
    }
  }
  return -1;
}

/**
 * Every `test(` / `it(` / `describe(` / `suite(` call in a file whose first argument is a string literal, with its
 * `.skip` / `.todo` / `.only` modifier, its options argument (an object literal read to its balanced closing brace,
 * or a bare identifier followed by another argument) and the text up to the next such call (its body).
 */
function parseTests(text: string): ParsedTest[] {
  const re = /(?:^|[^\w'"`.$])(test|it|describe|suite)(?:\.(skip|todo|only))?\(\s*(['"`])((?:\\.|(?!\3)[^\\])*)\3\s*/g;
  const found: { index: number; end: number; kind: string; name: string; modifier: string | undefined; options: string }[] = [];
  for (const m of text.matchAll(re)) {
    let end = (m.index ?? 0) + m[0].length;
    let options = '';
    if (text.charAt(end) === ',') {
      const rest = text.slice(end + 1);
      const ws = rest.length - rest.trimStart().length;
      const argStart = end + 1 + ws;
      if (text.charAt(argStart) === '{') {
        const close = closingBrace(text, argStart);
        options = close > -1 ? text.slice(argStart, close) : text.slice(argStart);
        end = close > -1 ? close : text.length;
      } else {
        // `test(name, O, fn)`: an identifier followed by a comma is the options object; `test(name, fn)` is not
        const ident = /^([A-Za-z_$][\w$]*)\s*,/.exec(text.slice(argStart));
        if (ident && ident[1] !== 'async' && ident[1] !== 'function') {
          options = ident[1] ?? '';
          end = argStart + ident[0].length;
        }
      }
    }
    found.push({ index: m.index ?? 0, end, kind: m[1] ?? '', name: m[4] ?? '', modifier: m[2], options });
  }
  return found.map((f, i) => ({
    kind: f.kind,
    name: f.name,
    modifier: f.modifier,
    options: f.options,
    body: text.slice(f.end, i + 1 < found.length ? found[i + 1]!.index : text.length),
  }));
}

/** The object literal `const NAME = { … }` / `let` / `var` declares in `text`, balanced; null when there is none. */
function objectDeclared(text: string, name: string): string | null {
  const decl = new RegExp(`\\b(?:const|let|var)\\s+${name.replace(/\$/g, '\\$')}\\s*(?::[^=]*)?=\\s*\\{`).exec(text);
  if (!decl) return null;
  const open = decl.index + decl[0].length - 1;
  const close = closingBrace(text, open);
  return close > -1 ? text.slice(open, close) : null;
}

/**
 * The options of a test as one object literal with every identifier and spread resolved from the file's own
 * `const X = { … }` declarations, or null when any part cannot be resolved statically (an import, a call, a
 * computed value): for a T1 test, unresolvable options are refused outright.
 */
function resolveOptions(options: string, text: string, depth = 0): string | null {
  if (options === '' || depth > 8) return options === '' ? '' : null;
  if (!options.startsWith('{')) {
    const declared = objectDeclared(text, options);
    return declared === null ? null : resolveOptions(declared, text, depth + 1);
  }
  let out = options;
  const spread = /\.\.\.\s*([A-Za-z_$][\w$]*|\{)/;
  for (let m = spread.exec(out); m; m = spread.exec(out)) {
    const inner = m[1] === '{' ? closingBrace(out, m.index + m[0].length - 1) : -1;
    const value = m[1] === '{' ? (inner > -1 ? out.slice(m.index + m[0].length - 1, inner) : null) : objectDeclared(text, m[1] ?? '');
    if (value === null) return null;
    const resolved = resolveOptions(value, text, depth + 1);
    if (resolved === null) return null;
    const end = m[1] === '{' ? inner : m.index + m[0].length;
    out = `${out.slice(0, m.index)}${resolved.slice(1, -1)}${out.slice(end)}`;
  }
  // a computed key (`['skip']: true`) or a nested spread that survived is not something a regex can judge
  if (/\[\s*['"`]/.test(out) || out.includes('...')) return null;
  return out;
}

/** The silencers a resolved options object carries, or 'cannot be resolved statically'. */
function optionSilencers(options: string, text: string): string[] {
  const resolved = resolveOptions(options, text);
  if (resolved === null) return ['options that cannot be resolved statically'];
  return SILENCERS.filter(([l, re]) => l.endsWith('option') && re.test(resolved)).map(([l]) => l);
}

test('known-issues.json decodes and names the backend T1 areas', () => {
  const list = loadList();
  const files = t1Files(list);
  assert.ok(files.length >= 10, `expected the sessions/account/entries/onboarding/diagnostics suites, got ${files.length}`);
  for (const must of ['tests/sessions-store.test.ts', 'tests/account-deletion.test.ts', 'tests/entries.test.ts', 'tests/onboarding-doors.test.ts', 'tests/diagnostics.test.ts']) {
    assert.ok(files.includes(must), `${must} is a T1 file`);
  }
  assert.ok(namePatterns(list).length >= 1, 'the list carries the T1 name patterns');
  assert.ok(isT1Name(list, 'an explicit idempotency key always wins'), 'idempot is a T1 name');
  assert.ok(!isT1Name(list, 'a plain name'));
  for (const issue of list.issues.filter((i) => i.repo === 'backend')) {
    const t1 = isT1File(list, issue.file) || isT1Name(list, issue.test);
    if (t1) {
      assert.equal(issue.tier, 'T1', `${issue.test} is in a T1 area`);
      assert.equal(issue.action, 'tag', `${issue.test} is T1: never skipped`);
    }
    assert.ok(issue.fixBite, `${issue.test} names no fix bite`);
    if (issue.action === 'skip') assert.ok(list.openFixBites.includes(issue.fixBite), `${issue.test} skips on a fix bite that is not open`);
  }
});

test('no backend T1 test file skips, todos or focuses a test, from the call, the context or an options object', () => {
  for (const rel of t1Files(loadList())) {
    const text = read(rel);
    for (const [label, re] of [...SILENCERS, ...BLOCK_SILENCERS]) assert.equal(re.test(text), false, `${rel} contains ${label}`);
    for (const t of parseTests(text)) {
      assert.deepEqual(optionSilencers(t.options, text), [], `${rel}: test "${t.name}" carries options that silence it or cannot be read`);
    }
  }
});

test('no backend test that is T1 by name, in any test file, is skipped, todoed or focused', () => {
  const list = loadList();
  let byName = 0;
  for (const rel of allTestFiles().filter((p) => !isT1File(list, p))) {
    const text = read(rel);
    const t1 = parseTests(text).filter((t) => isT1Name(list, t.name));
    if (t1.length === 0) continue;
    byName += t1.length;
    for (const [label, re] of BLOCK_SILENCERS) assert.equal(re.test(text), false, `${rel} holds a T1 test and contains ${label}`);
    // a describe/suite's options skip every test inside it, so no suite in a file holding a T1 test may carry them
    for (const s of parseTests(text).filter((p) => p.kind === 'describe' || p.kind === 'suite')) {
      assert.deepEqual(optionSilencers(s.options, text), [], `${rel} holds a T1 test and suite "${s.name}" carries options that silence it or cannot be read`);
    }
    for (const t of t1) {
      assert.equal(t.modifier, undefined, `${rel}: T1 test "${t.name}" is .${t.modifier}`);
      assert.deepEqual(optionSilencers(t.options, text), [], `${rel}: T1 test "${t.name}" carries options that silence it or cannot be read`);
      for (const [label, re] of SILENCERS.filter(([l]) => !l.endsWith('option'))) {
        assert.equal(re.test(t.body), false, `${rel}: T1 test "${t.name}" calls ${label} in its body`);
      }
    }
  }
  assert.ok(byName >= 1, 'dedup-key names the idempotency key tests, which are T1 by name');
});

test('no backend test file takes skip, todo or only as a value or by a computed key', () => {
  for (const rel of allTestFiles().filter((p) => p !== 'tests/known-issues.test.ts')) {
    const text = read(rel);
    for (const [label, re] of VALUE_SILENCERS) assert.equal(re.test(text), false, `${rel} contains ${label}`);
  }
  const caught = (src: string) => VALUE_SILENCERS.filter(([, re]) => re.test(src)).map(([l]) => l);
  for (const src of ['const tt = test.skip;', 'const tt = test.skip.bind(test);', "test['skip']('x', () => {});", 'const f = it.only', 'x = t.todo\n']) {
    assert.ok(caught(src).length >= 1, `${src} should be refused`);
  }
  for (const src of ["test.skip('x', () => {});", "replies.next = { access_token: 'a.only' };", "test('x', { skip: 'n/a' }, () => {});", 'const skipped = 1;']) {
    assert.deepEqual(caught(src), [], `${src} is not a value use`);
  }
});

test('every test file is listed, nested folders included', () => {
  const root = mkdtempSync(join(tmpdir(), 'known-issues-'));
  try {
    mkdirSync(join(root, 'nested', 'deeper'), { recursive: true });
    for (const f of ['top.test.ts', 'helper.ts', join('nested', 'a.test.ts'), join('nested', 'deeper', 'b.test.ts')]) writeFileSync(join(root, f), '');
    assert.deepEqual(allTestFiles(root), ['tests/nested/a.test.ts', 'tests/nested/deeper/b.test.ts', 'tests/top.test.ts']);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test('the parser reads names, modifiers, options and bodies', () => {
  const src = [
    "test('a plain one', { timeout: 5000, skip: true }, async (t) => { t.skip(); });",
    "it.todo('a todo one', () => {});",
    'test(`a template ${x}`, () => { assert.ok(1); });',
    "test('nested options', { concurrency: { limit: 1 }, skip: true }, () => {});",
    "test('an identifier', O, () => {});",
    "test('a bare callback', handler);",
  ].join('\n');
  const parsed = parseTests(src);
  assert.deepEqual(parsed.map((t) => [t.name, t.modifier, t.options]), [
    ['a plain one', undefined, '{ timeout: 5000, skip: true }'],
    ['a todo one', 'todo', ''],
    ['a template ${x}', undefined, ''],
    ['nested options', undefined, '{ concurrency: { limit: 1 }, skip: true }'],
    ['an identifier', undefined, 'O'],
    ['a bare callback', undefined, ''],
  ]);
  assert.ok(parsed[0]!.body.includes('t.skip()'));
  assert.ok(!parsed[1]!.body.includes('t.skip()'));
  const [skipOpt] = SILENCERS.filter(([l]) => l === 'skip option');
  assert.ok(skipOpt![1].test(parsed[0]!.options));
  assert.ok(!skipOpt![1].test('{ skipper: 1, limit: 10 }'));
  const [ctxSkip] = SILENCERS.filter(([l]) => l === '<x>.skip(');
  assert.ok(ctxSkip![1].test(parsed[0]!.body));
  // a suite's options are read like a test's, so a skipped suite holding a T1 test is caught
  const [group] = parseTests("describe('group', { skip: true }, () => { test('inner', () => {}); });");
  assert.deepEqual([group!.kind, group!.name, optionSilencers(group!.options, '')], ['describe', 'group', ['skip option']]);
  assert.ok(!ctxSkip![1].test("'a.skip('"));
});

test('options are read as balanced braces and resolved through the file\'s own const objects; anything else is refused', () => {
  const file = [
    'const O = { skip: true };',
    'const T: TestOptions = { timeout: 5000 };',
    'const N = { concurrency: { limit: 1 }, ...O };',
    "test('nested', { concurrency: { limit: 1 }, skip: true }, () => {});",
    "test('ident', O, () => {});",
    "test('spread', { ...O, timeout: 1 }, () => {});",
    "test('deep', { ...N }, () => {});",
    "test('clean', { timeout: 5000 }, () => {});",
    "test('clean ident', T, () => {});",
    "test('clean spread', { ...T, concurrency: 2 }, () => {});",
    "test('quoted key', { 'skip': 'flaky' }, () => {});",
    "test('shorthand', { timeout, skip }, () => {});",
    "test('computed', { ['skip']: true }, () => {});",
    "test('imported', IMPORTED, () => {});",
    "test('call', { ...opts() }, () => {});",
    "test('none', () => {});",
  ].join('\n');
  const byName = Object.fromEntries(parseTests(file).map((t) => [t.name, optionSilencers(t.options, file)]));
  assert.deepEqual(byName, {
    nested: ['skip option'],
    ident: ['skip option'],
    spread: ['skip option'],
    deep: ['skip option'],
    clean: [],
    'clean ident': [],
    'clean spread': [],
    'quoted key': ['skip option'],
    shorthand: ['skip option'],
    computed: ['options that cannot be resolved statically'],
    imported: ['options that cannot be resolved statically'],
    call: ['options that cannot be resolved statically'],
    none: [],
  });
});

test("door-suite's two N/A skips live only in tests/support/door-suite.ts, each behind the spec check that makes them N/A", () => {
  const suite = read(`tests/${DOOR_SUITE}`);
  const skips = [...suite.matchAll(/\{\s*skip\s*:\s*'([^']+)'/g)].map((m) => m[1]);
  assert.deepEqual(skips, ['this door names no thing by id', 'this door does not call the agent']);
  // a skip is reached only from the else-branch of the capability it names
  const byId = suite.indexOf("{ skip: 'this door names no thing by id' }");
  const idGate = suite.lastIndexOf('if (spec.otherUsersThing)', byId);
  const idElse = suite.lastIndexOf('} else {', byId);
  assert.ok(idGate > -1 && idElse > idGate, 'the by-id skip sits in the else of if (spec.otherUsersThing)');
  const agent = suite.indexOf("{ skip: 'this door does not call the agent' }");
  const agentGate = suite.lastIndexOf('if (spec.agent)', agent);
  const agentElse = suite.lastIndexOf('} else {', agent);
  assert.ok(agentGate > -1 && agentElse > agentGate, 'the agent skips sit in the else of if (spec.agent)');
  // nowhere else under tests/support
  for (const f of readdirSync(join(TESTS, 'support')).filter((f) => f.endsWith('.ts') && `support/${f}` !== DOOR_SUITE)) {
    assert.equal(/[{,]\s*skip\s*[:,}]/.test(read(`tests/support/${f}`)), false, `tests/support/${f} has a skip`);
  }
});

test("a T1 door that names a thing by id passes otherUsersThing, so its suite run never hits the N/A skip", () => {
  const doors = t1Files(loadList()).filter((rel) => read(rel).includes('doorSuite('));
  assert.ok(doors.length >= 2, `expected the entries and onboarding door suites, got ${doors.join(', ')}`);
  let byId = 0;
  for (const rel of doors) {
    const blocks = read(rel).split('doorSuite(').slice(1);
    for (const [i, block] of blocks.entries()) {
      const end = block.indexOf('\n});');
      const body = block.slice(0, end > -1 ? end : block.length);
      const path = /path:\s*(['"`])(.*?)\1/.exec(body)?.[2] ?? '';
      // a path with an interpolated id (`/v2/entries/${stored.id}`) names a thing by id: the suite must get
      // otherUsersThing, so the by-id test runs for real and the N/A skip is never reached
      if (!path.includes('${')) continue;
      byId++;
      assert.ok(/otherUsersThing\s*:/.test(body), `${rel}: doorSuite block ${i + 1} (${path}) names a thing by id without otherUsersThing`);
    }
  }
  assert.ok(byId >= 1, 'entries-history names an entry by id');
});
