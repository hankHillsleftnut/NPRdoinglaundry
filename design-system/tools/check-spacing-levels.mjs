// node design-system/tools/check-spacing-levels.mjs [paths...]
// F620 (founder, 3 Dec): spacing by relationship (pipeline SPACING.md). Lists every `spacing:` argument (and Grid's
// `horizontalSpacing:` / `verticalSpacing:`) in new-design Swift (DesignSystemV2/ and Features/ by default) that is
// not a gap level: `RSpace.<level>`, an `RScaledSpace` value declared as `space` (`space.pair`), `RSpace.pair(at:)`,
// or 0. WARN ONLY for now: it prints the list and the count and always exits 0.
// The sweep PR (PLAN.md §6, P7) turns it into an error once every stack is on a level.
// A line can opt out with `// spacing-ok: <reason>` (or the literal check's `// literal-ok:`).
import { readFileSync, readdirSync, statSync, existsSync } from 'node:fs';
import { join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../../Retrospect/Retrospect/', import.meta.url));
export const defaultTargets = ['DesignSystemV2', 'Features'].map((d) => join(root, d));
const exempt = [/\/Generated\//, /\/RSpace\.swift$/];

const levels = '(optical|inside|pair|item|group|section)';
const allowed = [
  new RegExp(`^RSpace\\.${levels}$`), // a level
  /^RSpace\.(inside|pair|item)\(at:[^()]*\)$/, // a scaled level, worked out for a size
  /^(?:self\.)?(?:space|scaled)\.(inside|pair|item)$/, // an RScaledSpace value: space.pair (declare it as `space`)
  /^(0|0\.0|\.zero|RDimension\.space0)$/, // none
];

/** Whether one `spacing:` value is a gap level. A ternary passes when both of its branches do. */
export function isLevel(expr) {
  const e = expr.trim().replace(/^\((.*)\)$/s, '$1').trim();
  const ternary = splitTernary(e);
  if (ternary) return isLevel(ternary[0]) && isLevel(ternary[1]);
  return allowed.some((re) => re.test(e));
}

// `cond ? a : b` at depth 0 → [a, b]; null when the value isn't a ternary.
function splitTernary(e) {
  let depth = 0, q = -1;
  for (let i = 0; i < e.length; i++) {
    const c = e[i];
    if ('([{'.includes(c)) depth++;
    else if (')]}'.includes(c)) depth--;
    else if (depth === 0 && c === '?' && e[i + 1] === ' ' && q < 0) q = i;
    else if (depth === 0 && c === ':' && q >= 0) return [e.slice(q + 1, i), e.slice(i + 1)];
  }
  return null;
}

// Blank comments and string contents, keeping line breaks, so a `spacing:` in a comment or a string never counts.
function code(text) {
  let out = '', i = 0;
  while (i < text.length) {
    if (text.startsWith('//', i)) {
      const end = text.indexOf('\n', i);
      const stop = end < 0 ? text.length : end;
      const comment = text.slice(i, stop);
      out += /(spacing-ok|literal-ok):/.test(comment) ? ' \u0000OK' + ' '.repeat(Math.max(0, comment.length - 4)) : ' '.repeat(comment.length);
      i = stop;
    } else if (text.startsWith('/*', i)) {
      const end = text.indexOf('*/', i + 2);
      const stop = end < 0 ? text.length : end + 2;
      out += text.slice(i, stop).replace(/[^\n]/g, ' ');
      i = stop;
    } else if (text[i] === '"') {
      const triple = text.startsWith('"""', i);
      const close = triple ? '"""' : '"';
      let j = i + close.length;
      while (j < text.length && !text.startsWith(close, j)) j += text[j] === '\\' ? 2 : 1;
      const stop = Math.min(text.length, j + close.length);
      out += close + text.slice(i + close.length, j).replace(/[^\n]/g, ' ') + close;
      i = stop;
    } else out += text[i++];
  }
  return out;
}

/** Every `spacing:` argument in a Swift file that is not a gap level: [{ line, value }]. */
export function checkText(text) {
  const src = code(text);
  const found = [];
  for (const m of src.matchAll(/\b(?:spacing|horizontalSpacing|verticalSpacing):\s*/g)) {
    // the value runs to the next `,` or `)` at depth 0 (or a `{` that opens a closure or a body)
    let depth = 0, i = m.index + m[0].length;
    const start = i;
    for (; i < src.length; i++) {
      const c = src[i];
      if (depth === 0 && (c === ',' || c === ')' || c === '{' || c === '\n')) break;
      if ('([{'.includes(c)) depth++;
      else if (')]}'.includes(c)) depth--;
    }
    const value = src.slice(start, i).trim();
    const line = src.slice(0, m.index).split('\n').length;
    const lineText = src.split('\n')[line - 1];
    if (!value || lineText.includes('\u0000OK')) continue;
    // a declaration (`spacing: CGFloat`, `spacing: CGFloat = …`, `case spacing:`) is not a call site
    if (/^[A-Z]\w*\??(\s*=.*)?$/.test(value) && !/^[A-Z]\w*\./.test(value)) continue;
    if (!isLevel(value)) found.push({ line, value });
  }
  return found;
}

/** Scan the tree: [{ file, line, value }]. */
export function scanTree(targets = defaultTargets) {
  const files = [];
  const walk = (p) => {
    if (!existsSync(p)) return;
    if (statSync(p).isDirectory()) return readdirSync(p).sort().forEach((f) => walk(join(p, f)));
    if (p.endsWith('.swift') && !exempt.some((r) => r.test(p))) files.push(p);
  };
  targets.forEach(walk);
  return files.flatMap((file) => checkText(readFileSync(file, 'utf8')).map((w) => ({ file, ...w })));
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const targets = process.argv.slice(2).length ? process.argv.slice(2) : defaultTargets;
  const warnings = scanTree(targets);
  for (const w of warnings) console.log(`warning: ${relative(root, w.file)}:${w.line}: spacing is not a gap level (RSpace): ${w.value}`);
  console.log(`${warnings.length} spacing argument(s) not on a gap level (RSpace.*, RScaledSpace or 0). Warning only; see SPACING.md.`);
  if (process.env.GITHUB_ACTIONS && warnings.length) {
    console.log(`::warning title=Spacing levels::${warnings.length} spacing argument(s) not on a gap level (RSpace.*, RScaledSpace or 0)`);
  }
}
