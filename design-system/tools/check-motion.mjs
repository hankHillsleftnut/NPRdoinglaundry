// node design-system/tools/check-motion.mjs [paths...]
// P.motion-lint: fails (exit 1) when new-design Swift animates outside the motion tokens
// (design-system/principles/motion-and-transitions.md, motion-system.md). Six rules:
//   (a) .linear                                   use RMotion
//   (b) .easeInOut / .easeIn / .easeOut           use RMotion
//   (c) .animation(.default / withAnimation(.default
//   (d) withAnimation with no argument, or an implicit Animation (.snappy, .spring(...)),
//       the argument may sit on the next line: it must name an RMotion token or an identifier
//   (e) a bare .transition(.opacity) (a pure cross-fade double-prints letters) unless the file is
//       at its count in motion-allowlist.json; the list only shrinks: a count above OR below fails
//   (f) UIScreen.main.bounds                      use size classes / GeometryReader / safe area
// Two more rules, as lists that only shrink (interaction-allowlist.json; a count above OR below fails):
//   (g) a bare .toolbar(.hidden, for: .navigationBar) in Features/   use .rPushedPage() (Page Slide)
//   (h) .move(edge: .bottom) in Features/                            use rSheet (Sheet Rise)
// Scans DesignSystemV2/, Features/, Platform/ and Sandbox/ by default (old Views/ is retired and not linted).
// Generated/, RMotionExtras.swift and RMotionLab.swift (where the tokens live) are exempt.
// A line opts out with `// motion-ok: <reason>` (a reason is required) or `// literal-ok: <reason>`.
import { readFileSync, readdirSync, statSync, existsSync } from 'node:fs';
import { join, relative, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

export const repoRoot = resolve(new URL('../../', import.meta.url).pathname);
const appRoot = join(repoRoot, 'Retrospect/Retrospect');
export const defaultTargets = ['DesignSystemV2', 'Features', 'Platform', 'Sandbox'].map((d) => join(appRoot, d));
export const allowlistPath = join(repoRoot, 'design-system/tools/motion-allowlist.json');
const exempt = [/\/Generated\//, /\/RMotionExtras\.swift$/, /\/RMotionLab\.swift$/];

const FIX_MOTION = 'use RMotion (motion-system.md)';
const rules = [
  [/\.linear\b/, `raw curve .linear: ${FIX_MOTION}`],
  [/\.ease(InOut|In|Out)\b/, `raw curve .easeIn/Out: ${FIX_MOTION}`],
  [/(withAnimation|\.animation)\(\s*\.default\b/, `default animation: ${FIX_MOTION}`],
  [/UIScreen\.main\.bounds/, 'UIScreen.main.bounds: use size classes / GeometryReader / safe area (ios-adaptive-layout)'],
];
const bareOpacityRe = /\.transition\(\s*\.opacity\s*\)/g;
const bareOpacityMsg = 'bare cross-fade .transition(.opacity): animate it with a token (.opacity.animation(RMotion...)) or use a named transition';

// A string interpolation \( ... ) is executable code: copy it out (balanced parens, nested
// "..." literals skipped) and return the index just past its closing paren.
const interp = (line, i, emit) => {
  let depth = 0;
  i += 1; // past the backslash
  while (i < line.length) {
    const ch = line[i];
    if (ch === '"') { i++; while (i < line.length && line[i] !== '"') i += line[i] === '\\' ? 2 : 1; i++; continue; }
    if (ch === '(') depth++;
    if (ch === ')') depth--;
    emit(ch);
    i++;
    if (depth === 0) break;
  }
  return i;
};

// Strip string literal contents and // comments, line by line, keeping line numbers. Multi-line
// """ strings span lines; a /* */ block comment is also dropped (Swift nests them: only the
// outermost */ resumes scanning). Returns [code lines, raw lines, comment lines], where a comment
// line is the text of the real trailing // comment (outside strings), or '' when there is none.
export const stripLines = (text) => {
  const raw = text.split('\n');
  const out = [];
  const comments = [];
  let inMulti = false; // inside """ ... """
  let blockDepth = 0; // nesting depth inside /* ... */
  for (const line of raw) {
    let code = '';
    let comment = '';
    let i = 0;
    let inStr = false;
    while (i < line.length) {
      if (blockDepth > 0) {
        if (line.startsWith('*/', i)) { blockDepth--; i += 2; }
        else if (line.startsWith('/*', i)) { blockDepth++; i += 2; }
        else i++;
        continue;
      }
      if (inMulti) {
        if (line.startsWith('\\(', i)) { i = interp(line, i, (c) => { code += c; }); continue; }
        if (line[i] === '\\') { i += 2; continue; }
        if (line.startsWith('"""', i)) { inMulti = false; code += '""'; i += 3; } else i++;
        continue;
      }
      if (inStr) {
        if (line.startsWith('\\(', i)) { i = interp(line, i, (c) => { code += c; }); continue; }
        if (line[i] === '\\') { i += 2; continue; }
        if (line[i] === '"') { inStr = false; code += '"'; }
        i++;
        continue;
      }
      if (line.startsWith('"""', i)) { inMulti = true; i += 3; continue; }
      if (line[i] === '"') { inStr = true; code += '"'; i++; continue; }
      if (line.startsWith('//', i)) { comment = line.slice(i); break; }
      if (line.startsWith('/*', i)) { blockDepth = 1; i += 2; continue; }
      code += line[i];
      i++;
    }
    out.push(code);
    comments.push(comment);
  }
  return [out, raw, comments];
};

// The opt-out is read from the real // comment only, never from a string literal's contents.
const optOut = (comment) => {
  const m = /\/\/.*\b(motion-ok|literal-ok):(.*)$/.exec(comment);
  if (!m) return null;
  return { reason: m[2].trim(), kind: m[1] };
};

// Problems for one file's text, and its bare cross-fade count. `file` is the repo-relative path
// (the allowlist key; exemption is matched on it too).
export const analyze = (file, text, allowlist) => {
  if (exempt.some((r) => r.test('/' + file))) return { problems: [], bare: 0 };
  const problems = [];
  const push = (line, message, rawLine) => problems.push({ file, line, message, source: rawLine.trim() });
  const [code, raw, comments] = stripLines(text);
  const skip = new Set(); // 1-based lines with a valid opt-out
  raw.forEach((rawLine, i) => {
    const o = optOut(comments[i]);
    if (!o) return;
    if (o.kind === 'motion-ok' && !o.reason) push(i + 1, 'motion-ok: needs a reason', rawLine);
    else skip.add(i + 1);
  });

  let bare = 0;
  code.forEach((c, i) => {
    const n = i + 1;
    if (skip.has(n)) return;
    for (const [re, msg] of rules) {
      if (re.test(c)) { push(n, msg, raw[i]); break; }
    }
    const hits = c.match(bareOpacityRe);
    if (hits) bare += hits.length;
  });

  // (d) withAnimation: argument may wrap to the next line. Walk the joined code.
  const joined = code.join('\n');
  for (const m of joined.matchAll(/\bwithAnimation\b/g)) {
    const line = joined.slice(0, m.index).split('\n').length;
    if (skip.has(line)) continue;
    let j = m.index + m[0].length;
    while (j < joined.length && /\s/.test(joined[j])) j++;
    let bad = false;
    if (joined[j] === '{' || j >= joined.length) bad = true; // withAnimation { ... }
    else if (joined[j] === '(') {
      j++;
      while (j < joined.length && /\s/.test(joined[j])) j++;
      if (joined[j] === '.' || joined[j] === ')') bad = true; // implicit Animation, or ()
    }
    if (bad && !problems.some((p) => p.line === line && p.message.startsWith('default animation'))) {
      push(line, `withAnimation without a token: name an RMotion token or an identifier, ${FIX_MOTION}`, raw[line - 1]);
    }
  }

  // (e) the ratcheting allowlist
  const entry = allowlist[file];
  const allowed = entry ? entry.opacityTransitions : 0;
  if (bare > allowed) {
    let seen = 0;
    code.forEach((c, i) => {
      if (skip.has(i + 1)) return;
      for (const _ of c.match(bareOpacityRe) || []) {
        seen++;
        if (seen > allowed) push(i + 1, entry ? `${bareOpacityMsg} (allowlist allows ${allowed})` : bareOpacityMsg, raw[i]);
      }
    });
  } else if (entry && bare < allowed) {
    push(0, `tighten the allowlist: motion-allowlist.json allows ${allowed} .transition(.opacity) here, found ${bare}`, '');
  }
  problems.sort((x, y) => x.line - y.line);
  return { problems, bare };
};

// (g) and (h): counted per file in Features/, against interaction-allowlist.json (patterns in
// design-system/principles/interaction-patterns.md). Returns the counts and any problems.
export const interactionListPath = join(repoRoot, 'design-system/tools/interaction-allowlist.json');
const hiddenToolbarRe = /\.toolbar\(\s*\.hidden\s*,\s*for:\s*\.navigationBar\s*\)/g;
const bottomSlideRe = /\.move\(\s*edge:\s*\.bottom\s*\)/g;
export const analyzeInteraction = (file, text, list = {}) => {
  const counts = { hiddenToolbars: 0, bottomSlides: 0 };
  if (!file.includes('/Features/')) return { problems: [], counts };
  const problems = [];
  const [code, raw, comments] = stripLines(text);
  const entry = list[file] || {};
  const seen = { hiddenToolbars: 0, bottomSlides: 0 };
  // matched across lines (SwiftFormat may wrap the call), so the code is joined and each match mapped back to its line
  const joined = code.join('\n');
  const rulesG = [
    ['hiddenToolbars', hiddenToolbarRe, 'hidden navigation bar: use .rPushedPage() (Page Slide, interaction-patterns.md)'],
    ['bottomSlides', bottomSlideRe, '.move(edge: .bottom) slide-up: use rSheet (Sheet Rise, interaction-patterns.md)'],
  ];
  for (const [key, re, msg] of rulesG) {
    for (const m of joined.matchAll(re)) {
      const line = joined.slice(0, m.index).split('\n').length;
      if (optOut(comments[line - 1])) continue;
      counts[key]++;
      seen[key]++;
      if (seen[key] > (entry[key] || 0)) problems.push({ file, line, message: entry[key] ? `${msg} (list allows ${entry[key]})` : msg, source: raw[line - 1].trim() });
    }
  }
  for (const [key] of rulesG) {
    if ((entry[key] || 0) > counts[key]) problems.push({ file, line: 0, message: `tighten interaction-allowlist.json: allows ${entry[key]} ${key} here, found ${counts[key]}`, source: '' });
  }
  return { problems, counts };
};

export const checkText = (file, text, allowlist) => analyze(file, text, allowlist).problems;

export const scanTree = (targets, allowlist = JSON.parse(readFileSync(allowlistPath, 'utf8'))) => {
  const files = [];
  const walk = (p) => {
    if (!existsSync(p)) return;
    if (statSync(p).isDirectory()) return readdirSync(p).sort().forEach((f) => walk(join(p, f)));
    if (p.endsWith('.swift') && !exempt.some((r) => r.test(p))) files.push(p);
  };
  targets.forEach(walk);
  const problems = [];
  const bareOpacity = {};
  const interaction = {};
  const interactionList = existsSync(interactionListPath) ? JSON.parse(readFileSync(interactionListPath, 'utf8')) : {};
  for (const abs of files) {
    const file = relative(repoRoot, abs);
    const text = readFileSync(abs, 'utf8');
    const found = analyze(file, text, allowlist);
    problems.push(...found.problems);
    bareOpacity[file] = found.bare;
    const inter = analyzeInteraction(file, text, interactionList);
    problems.push(...inter.problems);
    interaction[file] = inter.counts;
  }
  for (const file of Object.keys(interactionList)) {
    if (!(file in interaction)) problems.push({ file, line: 0, message: 'tighten interaction-allowlist.json: file not scanned (moved, deleted or outside the lint tree)', source: '' });
  }
  // allowlist entries whose file is gone or outside the scan
  for (const file of Object.keys(allowlist)) {
    if (!(file in bareOpacity)) problems.push({ file, line: 0, message: 'tighten the allowlist: file not scanned (moved, deleted or outside the lint tree)', source: '' });
  }
  return { problems, files, bareOpacity, interaction };
};

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  const targets = process.argv.slice(2).length ? process.argv.slice(2).map((p) => resolve(p)) : defaultTargets;
  const { problems, files } = scanTree(targets);
  for (const p of problems) console.log(`${p.file}:${p.line}: ${p.message}${p.source ? `\n    ${p.source}` : ''}`);
  console.log(`${files.length} files checked, ${problems.length} motion problem(s).`);
  process.exit(problems.length ? 1 : 0);
}
