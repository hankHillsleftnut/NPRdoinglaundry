/**
 * P.flake acceptance, backend side: a T1 test (sessions, account, entries, onboarding doors, diagnostics,
 * corrections, conversation) is never silenced. The T1 globs come from the one list,
 * Retrospect/RetrospectTests/known-issues.json (t1Areas, repo "backend"), the same list the app's
 * KnownIssuesTests.swift and pipeline/tools/flake.py read.
 */
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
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

/** `tests/<name>` for every test file under backend/tests that a backend T1 glob matches. */
function t1Files(list: List): string[] {
  const globs = backendGlobs(list);
  return readdirSync(TESTS)
    .filter((f) => f.endsWith('.test.ts'))
    .map((f) => `tests/${f}`)
    .filter((p) => globs.some((g) => g.test(p)))
    .sort();
}

function read(rel: string): string {
  return readFileSync(join(TESTS, '..', rel), 'utf8');
}

// the silencers node:test offers; `'a.only'` inside a string is not one, so the call shapes are matched
const SILENCERS: [string, RegExp][] = [
  ['test.skip(', /(?:^|[^\w'"`.])(?:test|it|describe|suite)\.skip\(/m],
  ['test.todo(', /(?:^|[^\w'"`.])(?:test|it|describe|suite)\.todo\(/m],
  ['.only(', /(?:^|[^\w'"`.])(?:test|it|describe|suite)\.only\(/m],
  ['{ skip', /\{\s*skip\s*:/],
  ['{ todo', /\{\s*todo\s*:/],
];

test('known-issues.json decodes and names the backend T1 areas', () => {
  const list = loadList();
  const files = t1Files(list);
  assert.ok(files.length >= 10, `expected the sessions/account/entries/onboarding/diagnostics suites, got ${files.length}`);
  for (const must of ['tests/sessions-store.test.ts', 'tests/account-deletion.test.ts', 'tests/entries.test.ts', 'tests/onboarding-doors.test.ts', 'tests/diagnostics.test.ts']) {
    assert.ok(files.includes(must), `${must} is a T1 file`);
  }
  for (const issue of list.issues.filter((i) => i.repo === 'backend')) {
    const t1 = backendGlobs(list).some((g) => g.test(issue.file));
    if (t1) {
      assert.equal(issue.tier, 'T1', `${issue.test} is in a T1 area`);
      assert.equal(issue.action, 'tag', `${issue.test} is T1: never skipped`);
    }
    assert.ok(issue.fixBite, `${issue.test} names no fix bite`);
    if (issue.action === 'skip') assert.ok(list.openFixBites.includes(issue.fixBite), `${issue.test} skips on a fix bite that is not open`);
  }
});

test('no backend T1 test file skips, todos or focuses a test', () => {
  for (const rel of t1Files(loadList())) {
    const text = read(rel);
    for (const [label, re] of SILENCERS) assert.equal(re.test(text), false, `${rel} contains ${label}`);
  }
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
    assert.equal(/\{\s*skip\s*:/.test(read(`tests/support/${f}`)), false, `tests/support/${f} has a skip`);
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
