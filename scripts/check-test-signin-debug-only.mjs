#!/usr/bin/env node
// B.test-signin (change 32): the test-only sign-in must be impossible in a Release build. Two proofs.
//
//   1. From the source (always; CI runs it):
//        node scripts/check-test-signin-debug-only.mjs [appRoot]        (default Retrospect/Retrospect)
//      - each file in DEBUG_ONLY_FILES exists and is, apart from comments and blank lines, one `#if DEBUG` ... `#endif`
//        block with no `#else` / `#elseif` of its own (so no part of it can compile in Release);
//      - in every other Swift file, every line that mentions the test sign-in (MARKERS) is inside `#if DEBUG`
//        (an `#else` branch of `#if DEBUG` counts as Release, and fails);
//      - no build configuration other than Debug defines DEBUG for Swift, so `#if DEBUG` really is debug-only. This part
//        fails closed: every configuration must be read, conditional settings and list-form flags count, an .xcconfig
//        is refused, and every shared scheme must archive with Release (scanProject).
//   2. From a built app (run on EVERY archive before an upload: pipeline/deploy/app-upload-checklist.md):
//        node scripts/check-test-signin-debug-only.mjs --app <path to Retrospect.app or the .xcarchive>
//      - no file in the bundle contains any of BINARY_MARKERS.
import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { join, relative, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import { withoutComments } from './check-new-backend-only.mjs';

export const DEBUG_ONLY_FILES = ['Platform/Session/TestSignIn.swift', 'Platform/Backend/TestSignInDoor.swift'];
/** What a line of code says when it touches the test sign-in (strings included). */
export const MARKERS = [/TestSignIn/, /RETRO_TEST_SIGNIN/, /auth\/test\b/, /ephemeralForTestSignIn/];
/** What the compiled test sign-in would leave in a binary. */
export const BINARY_MARKERS = ['RETRO_TEST_SIGNIN', '/v2/auth/test', '-TestSignIn', 'test sign-in:', 'TestSignInDoor'];

function swiftFiles(dir) {
  const out = [];
  for (const name of readdirSync(dir)) {
    const full = join(dir, name);
    if (statSync(full).isDirectory()) out.push(...swiftFiles(full));
    else if (name.endsWith('.swift')) out.push(full);
  }
  return out;
}

/**
 * For each line: is it compiled only when DEBUG is set? Follows `#if` nesting. A region is debug-only when some
 * enclosing `#if DEBUG` (exactly that condition) is in its first branch; `#else` / `#elseif` of it is not.
 */
export function debugOnlyLines(text) {
  const lines = withoutComments(text).split('\n');
  const stack = []; // { debug: opened by `#if DEBUG`, first: still in the first branch }
  let inMultilineString = false; // between two """ lines: a `#if` there is text, not a directive
  return lines.map((raw) => {
    const line = raw.trim();
    const inside = () => stack.some((frame) => frame.debug && frame.first);
    const wasInString = inMultilineString;
    if ((raw.split('"""').length - 1) % 2 === 1) inMultilineString = !inMultilineString;
    if (wasInString) return { line: raw, debugOnly: inside(), directive: false };
    if (/^#if\b/.test(line)) {
      stack.push({ debug: /^#if\s+DEBUG\s*$/.test(line), first: true });
      return { line: raw, debugOnly: true, directive: true };
    }
    if (/^#(else|elseif)\b/.test(line)) {
      if (stack.length) stack[stack.length - 1].first = false;
      return { line: raw, debugOnly: true, directive: true };
    }
    if (/^#endif\b/.test(line)) {
      stack.pop();
      return { line: raw, debugOnly: true, directive: true };
    }
    return { line: raw, debugOnly: inside(), directive: false };
  });
}

/** Problems with one debug-only file: any code line outside `#if DEBUG`'s first branch. */
export function wholeFileProblems(rel, text) {
  const problems = [];
  const lines = debugOnlyLines(text);
  if (!lines.some((entry) => entry.directive && /^#if\s+DEBUG\s*$/.test(entry.line.trim()))) {
    problems.push(`${rel}: has no #if DEBUG at all`);
  }
  lines.forEach((entry, index) => {
    if (!entry.directive && entry.line.trim() !== '' && !entry.debugOnly) {
      problems.push(`${rel}:${index + 1}: code outside #if DEBUG in a debug-only file`);
    }
  });
  return problems;
}

export function scanSource(appRoot) {
  const problems = [];
  for (const rel of DEBUG_ONLY_FILES) {
    const full = join(appRoot, rel);
    if (!existsSync(full)) {
      problems.push(`${rel}: missing (the check would prove nothing)`);
      continue;
    }
    problems.push(...wholeFileProblems(rel, readFileSync(full, 'utf8')));
  }
  if (!existsSync(appRoot) || !statSync(appRoot).isDirectory()) throw new Error(`test sign-in check: ${appRoot} is missing`);
  for (const file of swiftFiles(appRoot)) {
    const rel = relative(appRoot, file).split(sep).join('/');
    if (DEBUG_ONLY_FILES.includes(rel)) continue;
    debugOnlyLines(readFileSync(file, 'utf8')).forEach((entry, index) => {
      if (entry.directive || entry.debugOnly) return;
      if (MARKERS.some((marker) => marker.test(entry.line))) {
        problems.push(`${rel}:${index + 1}: mentions the test sign-in outside #if DEBUG`);
      }
    });
  }
  return problems;
}

/**
 * `#if DEBUG` only protects a Release build if Release never defines DEBUG. This reads the project file and
 * FAILS CLOSED (f065): anything it cannot read is a problem, never a pass.
 *   - every `XCBuildConfiguration` must be read (the count is checked), whatever its name looks like;
 *   - in every configuration not named exactly `Debug`, no key starting with SWIFT_ACTIVE_COMPILATION_CONDITIONS
 *     (plain or conditional, e.g. `[sdk=iphoneos*]`) may hold DEBUG, and no OTHER_SWIFT_FLAGS (string or list,
 *     plain or conditional) may pass `-D DEBUG`;
 *   - no configuration may be based on an .xcconfig (this reader does not follow them).
 * One exception (founder, 8 Dec, N50: "keep it a separate app for now"): configurations named exactly `Demo` build
 * the Retro Demo, a separate app installed straight onto a phone, and may define DEBUG, but only while every
 * `Demo` configuration that names a bundle ID names the demo's own (`com.shauryanarang.RetroDemo` or under it) or a
 * test bundle (`.tests`, `.uitests`, never shipped), and at least one names the demo's. Demo with Retrospect's ID
 * fails like any other configuration. Archives still must use Release (scanProject), so Demo never reaches an upload.
 */
export const DEMO_CONFIGURATION = 'Demo';
export const DEMO_BUNDLE_ID = 'com.shauryanarang.RetroDemo';

/** Problems with the Demo configurations' bundle IDs; empty when DEBUG in Demo is allowed. */
export function demoIdentityProblems(blocks) {
  const ids = blocks
    .filter(([, , rawName]) => rawName.trim().replace(/^"(.*)"$/, '$1') === DEMO_CONFIGURATION)
    .flatMap(([, settings]) => [...`${settings}\n`.matchAll(/"?PRODUCT_BUNDLE_IDENTIFIER[^=\n]*=\s*"?([^";\n]+)"?;\n/g)].map((m) => m[1].trim()));
  const demo = (id) => id === DEMO_BUNDLE_ID || id.startsWith(`${DEMO_BUNDLE_ID}.`);
  const test = (id) => /\.(ui)?tests$/.test(id);
  const problems = ids.filter((id) => !demo(id) && !test(id))
    .map((id) => `project file: the Demo configuration defines DEBUG but builds ${id}, not the Retro Demo's own bundle ID`);
  if (!ids.some(demo)) problems.push(`project file: the Demo configuration defines DEBUG but no target builds ${DEMO_BUNDLE_ID}`);
  return problems;
}

export function projectProblems(pbxproj) {
  const total = (pbxproj.match(/isa = XCBuildConfiguration;/g) ?? []).length;
  if (!total) return ['project file: no build configurations found (the check would prove nothing)'];
  const problems = [];
  const blocks = [...pbxproj.matchAll(
    /isa = XCBuildConfiguration;\n(?:\t\t\t(?!buildSettings)[^\n]*\n)*\t\t\tbuildSettings = \{\n([\s\S]*?)\n\t\t\t\};\n\t\t\tname = ([^;\n]+);/g,
  )];
  if (blocks.length !== total) {
    problems.push(`project file: read ${blocks.length} of ${total} build configurations; one that could not be read might define DEBUG`);
  }
  if (/baseConfigurationReference/.test(pbxproj)) {
    problems.push('project file: a build configuration is based on an .xcconfig, which this check does not read; DEBUG could be defined there');
  }
  const demoProblems = demoIdentityProblems(blocks);
  for (const [, settings, rawName] of blocks) {
    const name = rawName.trim().replace(/^"(.*)"$/, '$1');
    if (name === 'Debug') continue;
    const values = (key) => [...`${settings}\n`.matchAll(new RegExp(`"?${key}[^=\\n]*=\\s*([\\s\\S]*?);\\n`, 'g'))].map((m) => m[1]);
    const inConditions = values('SWIFT_ACTIVE_COMPILATION_CONDITIONS').some((value) => /(^|[^A-Za-z0-9_])DEBUG($|[^A-Za-z0-9_])/.test(value));
    const inFlags = values('OTHER_SWIFT_FLAGS').some((value) => {
      // one flat list of words, however the value was written (a string, a list, quoted, escaped, passed through -Xfrontend)
      const words = value.replace(/[()",\\]/g, ' ').split(/\s+/).filter((word) => word && word !== '-Xfrontend');
      return words.some((word, index) => word === '-DDEBUG' || (word === '-D' && words[index + 1] === 'DEBUG'));
    });
    if (!(inConditions || inFlags)) continue;
    if (name === DEMO_CONFIGURATION) {
      for (const problem of demoProblems) if (!problems.includes(problem)) problems.push(problem);
    } else {
      problems.push(`project file: the ${name} configuration defines DEBUG for Swift, so #if DEBUG code would ship`);
    }
  }
  return problems;
}

/** Every file under dir whose name matches, skipping nothing: a missing folder throws. */
function filesNamed(dir, pattern) {
  const out = [];
  for (const name of readdirSync(dir)) {
    const full = join(dir, name);
    if (statSync(full).isDirectory()) out.push(...filesNamed(full, pattern));
    else if (pattern.test(name)) out.push(full);
  }
  return out;
}

/**
 * The whole project check: the project file (above), no .xcconfig file anywhere under `searchRoot`, and every
 * shared scheme archives with the `Release` configuration (an App Store or TestFlight upload is an archive).
 * What this cannot see is a setting passed on the `xcodebuild` command line; the scan of the built app
 * (`--app`, run on every archive: pipeline/deploy/app-upload-checklist.md) is the check nothing can fool.
 */
export function scanProject(projectDir, searchRoot) {
  const problems = projectProblems(readFileSync(join(projectDir, 'project.pbxproj'), 'utf8'));
  for (const file of filesNamed(searchRoot, /\.xcconfig$/)) {
    problems.push(`${relative(searchRoot, file)}: an .xcconfig file, which this check does not read; DEBUG could be defined there`);
  }
  const schemesDir = join(projectDir, 'xcshareddata', 'xcschemes');
  const schemes = existsSync(schemesDir) ? readdirSync(schemesDir).filter((name) => name.endsWith('.xcscheme')) : [];
  if (!schemes.length) problems.push('schemes: no shared scheme found, so which configuration an archive uses is unknown');
  for (const name of schemes) {
    const archive = /<ArchiveAction\b[^>]*?\bbuildConfiguration\s*=\s*"([^"]*)"/.exec(readFileSync(join(schemesDir, name), 'utf8'));
    if (!archive) problems.push(`schemes: ${name} has no archive configuration that can be read`);
    else if (archive[1] !== 'Release') problems.push(`schemes: ${name} archives with ${archive[1]}, not Release, so an upload could carry #if DEBUG code`);
  }
  return problems;
}

function allFiles(dir) {
  const out = [];
  for (const name of readdirSync(dir)) {
    const full = join(dir, name);
    if (statSync(full).isDirectory()) out.push(...allFiles(full));
    else out.push(full);
  }
  return out;
}

/** Every file in a built app that contains a marker (as UTF-8 or UTF-16 bytes). */
export function scanApp(appPath) {
  if (!existsSync(appPath) || !statSync(appPath).isDirectory()) throw new Error(`test sign-in check: no app at ${appPath}`);
  const files = allFiles(appPath);
  if (!files.length) throw new Error(`test sign-in check: ${appPath} is empty`);
  const problems = [];
  for (const file of files) {
    const bytes = readFileSync(file);
    for (const marker of BINARY_MARKERS) {
      if (bytes.includes(Buffer.from(marker, 'utf8')) || bytes.includes(Buffer.from(marker, 'utf16le'))) {
        problems.push(`${relative(appPath, file)}: contains "${marker}"`);
      }
    }
  }
  return { problems, files: files.length };
}


if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const appFlag = process.argv.indexOf('--app');
  if (appFlag !== -1) {
    const { problems, files } = scanApp(process.argv[appFlag + 1] ?? '');
    if (problems.length) {
      console.error(`Test sign-in in a built app: ${problems.length} problem(s)\n` + problems.map((p) => `  ${p}`).join('\n'));
      process.exit(1);
    }
    console.log(`Test sign-in in a built app: none of it is there (${files} files read)`);
  } else {
    const appRoot = process.argv[2] ?? 'Retrospect/Retrospect';
    const projectDir = process.argv[3] ?? join(appRoot, '..', 'Retrospect.xcodeproj');
    const problems = [...scanSource(appRoot), ...scanProject(projectDir, join(appRoot, '..'))];
    if (problems.length) {
      console.error(`Test sign-in is debug-only: ${problems.length} problem(s)\n` + problems.map((p) => `  ${p}`).join('\n'));
      process.exit(1);
    }
    console.log('Test sign-in is debug-only: clean');
  }
}
