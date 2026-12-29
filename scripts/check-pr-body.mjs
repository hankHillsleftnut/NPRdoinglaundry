#!/usr/bin/env node
// Every PR says what it was like before, what it is after, and why (Shaurya, 29 Dec 2026), so each change can be
// traced later. Reads the body from PR_BODY and the changed-line count from PR_LINES. Prints what is missing.
import { fileURLToPath } from 'node:url';

export const SECTIONS = ['Before', 'After', 'Why'];
/** Above this many changed lines the check adds a note. It never fails on size: a migration or fixture can be long. */
export const LARGE = 800;

/** Removes HTML comments; a second pass would find nothing, because each `<!--` is consumed to its end or the text's. */
export function withoutComments(text) {
  let out = '';
  let at = 0;
  for (;;) {
    const open = text.indexOf('<!--', at);
    if (open === -1) return out + text.slice(at);
    out += text.slice(at, open);
    const close = text.indexOf('-->', open + 4);
    if (close === -1) return out;
    at = close + 3;
  }
}

/** The names of the sections that are absent or empty. Any heading level counts. */
export function missingSections(body) {
  const lines = withoutComments(body ?? '').split(/\r?\n/);
  const filled = new Set();
  let current = null;
  let level = 0;
  for (const line of lines) {
    const heading = /^(#{1,6})\s+(.+?)\s*#*\s*$/.exec(line);
    if (heading) {
      const name = SECTIONS.find((s) => s.toLowerCase() === heading[2].replace(/[:.]$/, '').toLowerCase());
      // a deeper heading inside a section is that section's content
      if (name) [current, level] = [name, heading[1].length];
      else if (heading[1].length <= level) current = null;
    } else if (current && line.trim()) filled.add(current);
  }
  return SECTIONS.filter((s) => !filled.has(s));
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const missing = missingSections(process.env.PR_BODY);
  const lines = Number(process.env.PR_LINES ?? 0);
  if (lines > LARGE) console.log(`::notice::${lines} changed lines. Could this be two PRs?`);
  if (missing.length > 0) {
    console.log(`::error::This PR's description needs: ${missing.map((s) => `"## ${s}"`).join(', ')}`);
    process.exit(1);
  }
  console.log('Before, after and why are all there.');
}
