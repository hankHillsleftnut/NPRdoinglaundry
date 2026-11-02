/**
 * A legacy episode's script as spoken lines (BE3.x.ep; contract 03 §3 "Legacy
 * episodes"): split on blank lines into paragraphs, then each paragraph into
 * sentences. Pure; never logs.
 *
 * When unsure, keep words together: a missed split only makes one line
 * longer, a wrong split puts half a sentence on screen. So a full stop after
 * a known abbreviation ("dr.", "mrs."), a dotted short form ("e.g.", "i.e.",
 * "a.m.", "u.s.") or a single initial ("j.") never ends a sentence, and a
 * stop inside a number ("3.5") never does either (no space follows it).
 * Case is not used: the writer's scripts can be all lowercase.
 */

/** Short words that end in a full stop without ending the sentence. */
const ABBREVIATIONS: ReadonlySet<string> = new Set([
  'mr', 'mrs', 'ms', 'mx', 'dr', 'prof', 'st', 'jr', 'sr', 'vs', 'mt', 'ft', 'approx', 'cf', 'etc',
]);

/** A sentence end: terminators, then any closing quotes or brackets, then a space. */
// The lookbehind starts a match only at a run's first terminator, so a long run is linear, not quadratic.
const END = /(?<![.!?…])[.!?…]+["'”’)\]]*(?=\s)/g;

function keepsGoing(paragraph: string, stopAt: number): boolean {
  if (paragraph[stopAt] !== '.') return false;
  // The word the full stop is attached to (from the last space), without opening punctuation.
  const start = paragraph.lastIndexOf(' ', stopAt - 1) + 1;
  const word = paragraph.slice(start, stopAt).replace(/^["'“‘(\[]+/, '').toLowerCase();
  if (ABBREVIATIONS.has(word)) return true;
  if (/^\p{L}$/u.test(word) && word !== 'i' && word !== 'a') return true; // an initial: "j. smith" (never the words "i" or "a")
  return /^(\p{L}\.)+\p{L}$/u.test(word); // "e.g", "i.e", "a.m", "u.s"
}

/** One line of a script with where it begins. */
export interface LineSpan {
  text: string;
  /** Index of the line's first character in the string it was split from. */
  at: number;
}

/** One paragraph (whitespace already collapsed) as sentences, each with its offset in the paragraph. */
export function sentenceSpans(paragraph: string): LineSpan[] {
  const out: LineSpan[] = [];
  let from = 0;
  const push = (start: number, end: number) => {
    const piece = paragraph.slice(start, end);
    const lead = piece.length - piece.trimStart().length;
    const text = piece.trim();
    if (text) out.push({ text, at: start + lead });
  };
  for (const m of paragraph.matchAll(END)) {
    const stopAt = m.index;
    // A run like "..." or "?!" decides on its first character; only a lone "." can be an abbreviation.
    if (m[0].startsWith('.') && !m[0].startsWith('..') && keepsGoing(paragraph, stopAt)) continue;
    const end = stopAt + m[0].length;
    push(from, end);
    from = end;
  }
  push(from, paragraph.length);
  return out;
}

/** One paragraph (whitespace already collapsed) as sentences. */
export function sentences(paragraph: string): string[] {
  return sentenceSpans(paragraph).map((s) => s.text);
}

/** A line break as the script may carry it (CRLF, LF, or a lone CR), one break each: a CRLF is never read as CR then LF. */
const BREAK = '(?:\\r\\n|\\n|\\r(?!\\n))';
const PARAGRAPH_GAP = new RegExp(`${BREAK}[ \\t]*${BREAK}`, 'g');

/**
 * One paragraph of the ORIGINAL script with its whitespace collapsed (every
 * run of whitespace → one space, ends trimmed), and for each collapsed
 * character the index it came from: how a line's offset is mapped back to
 * the script the brain timed (BE.episode-times).
 */
function collapse(raw: string): { text: string; origin: number[] } {
  let text = '';
  const origin: number[] = [];
  for (let i = 0; i < raw.length; i++) {
    const c = raw[i]!;
    if (/\s/.test(c)) {
      if (text.length > 0 && !text.endsWith(' ')) { text += ' '; origin.push(i); }
    } else {
      text += c;
      origin.push(i);
    }
  }
  if (text.endsWith(' ')) { text = text.slice(0, -1); origin.pop(); }
  return { text, origin };
}

/**
 * The script as spoken lines with each line's offset in the original string:
 * paragraphs (split on a blank line, any line-break style), then sentences.
 * The texts are exactly `scriptLines`'; `at` points at the line's first
 * character in `script` itself, so it can meet the brain's word offsets.
 */
export function scriptLineSpans(script: string): LineSpan[] {
  const out: LineSpan[] = [];
  let start = 0;
  const paragraph = (raw: string, offset: number) => {
    const { text, origin } = collapse(raw);
    if (!text) return;
    for (const s of sentenceSpans(text)) out.push({ text: s.text, at: offset + origin[s.at]! });
  };
  for (const m of script.matchAll(PARAGRAPH_GAP)) {
    paragraph(script.slice(start, m.index), start);
    start = m.index + m[0].length;
  }
  paragraph(script.slice(start), start);
  return out;
}

/** The script as spoken lines, in order: paragraphs, then sentences. Empty or blank → []. */
export function scriptLines(script: string): string[] {
  return scriptLineSpans(script).map((s) => s.text);
}
