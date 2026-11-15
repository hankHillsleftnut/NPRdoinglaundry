import { z } from 'zod';
import { VIAS, viaFor, type Via } from './portrait-map.js';
import { kindLabelFor, MAX_TITLE_CHARS, titleFor } from './source-title.js';

/**
 * The search map (BE5.ask; contract 05 §6): the brain's `POST /search/answer`
 * answer shaped to `{ search }`. Pure: no I/O, no clock, no model. The brain
 * leaves `[n]` markers inside `summary` and gives no per-sentence sureness, so
 * every sentence is `sure: "unknown"` and `guessCount` 0 until BE5.4a. The
 * person's words (query, snippets, titles, the model's `why`) go in the
 * response and nowhere else; `counts` are numbers only.
 *
 * Y.source-names (change 22, F102): each source also carries `title` and
 * `kindLabel` (source-title.ts). It is done here and not in the brain's answer
 * shape because the door already looks each entry up for its `via`; the stored
 * title rides the same kind of read, and the fallback is a pure function of the
 * snippet the brain already sends.
 */

export const MAX_SENTENCES = 5;
export const MAX_SOURCES = 15;
export const MAX_SNIPPET_CHARS = 400;

/** The brain's three fixed abstain strings (retrospect-agent src/search/answer.ts), pinned by test. */
export const BRAIN_NOTHING_FOUND = 'Nothing in your bank speaks to this yet.';
export const BRAIN_COULD_NOT_WRITE = 'The answer could not be written this time; the sources are below.';
export const BRAIN_NOT_ANSWERED = 'Nothing in your bank really answers this.';

// ── What the brain answers (lenient: the door maps, it does not refuse) ───────
export const BrainSearch = z.object({
  summary: z.string().optional().default(''),
  abstained: z.boolean().optional().default(false),
  sources: z.array(z.object({
    n: z.number().int().positive(),
    kind: z.string(),
    id: z.string(),
    date: z.string().nullish(),
    snippet: z.string().nullish(),
  }).passthrough()).optional().default([]),
}).passthrough();
export type BrainSearch = z.infer<typeof BrainSearch>;

// ── What the door answers ─────────────────────────────────────────────────────
const SourceKind = z.enum(['entry', 'fact', 'answer', 'saved', 'unknown']);
export const SearchBody = z.object({
  id: z.string().uuid(),
  query: z.string(),
  outcome: z.enum(['found', 'abstained', 'unknown']),
  sentences: z.array(z.object({
    text: z.string(),
    cites: z.array(z.number().int().positive()),
    sure: z.enum(['certain', 'guess', 'unknown']),
  }).strict()).max(MAX_SENTENCES),
  guessCount: z.number().int().min(0),
  abstain: z.object({
    reason: z.enum(['nothingFound', 'notAnswered', 'couldNotWrite', 'ownWordsOnly', 'unknown']),
    why: z.string().optional(),
  }).strict().nullable(),
  sources: z.array(z.object({
    n: z.number().int().positive(),
    source: z.object({ kind: SourceKind, id: z.string() }).strict(),
    via: z.enum(VIAS),
    date: z.string().regex(/^\d{4}-\d{2}-\d{2}$/).optional(),
    // Y.source-names (F102): the name and kind a row shows ("Tenancy agreement" over "doc · mar 2025"). Always sent by the door;
    // optional in the schema so the target-shape fixtures written before it still validate.
    title: z.string().min(1).max(MAX_TITLE_CHARS).optional(),
    kindLabel: z.string().min(1).optional(),
    snippet: z.string().max(MAX_SNIPPET_CHARS),
    matches: z.array(z.object({ start: z.number().int().min(0), length: z.number().int().positive() }).strict()),
  }).strict()).max(MAX_SOURCES),
}).strict();
export type Search = z.infer<typeof SearchBody>;

export const SearchResponse = z.object({ search: SearchBody }).strict();
export type SearchResponse = z.infer<typeof SearchResponse>;

export interface SearchCounts {
  sources: number;
  sentences: number;
  outcome: 'found' | 'abstained';
  reason: string;
  droppedSentences: number;
  droppedSources: number;
  unknownSourceKinds: number;
  unknownVia: number;
  /** The one count the kit's log line can carry: dropped sentences + unknown source kinds + unknown vias. */
  dropped: number;
}

// ── matches ───────────────────────────────────────────────────────────────────
const fold = (s: string): string => s.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase();

/**
 * Every query word of 3+ letters in the snippet: case- and diacritic-insensitive,
 * all occurrences, UTF-16 offsets into the ORIGINAL snippet, sorted by start.
 * Folding is done per UTF-16 unit so offsets stay those of the original text.
 */
export function matchesIn(snippet: string, query: string): Array<{ start: number; length: number }> {
  const words = [...new Set(fold(query).split(/[^\p{L}\p{N}]+/u).filter((w) => [...w].length >= 3))];
  if (words.length === 0) return [];
  // Build the folded text with a map from folded index to original index.
  let folded = '';
  const origin: number[] = [];
  for (let i = 0; i < snippet.length;) {
    const cp = snippet.codePointAt(i)!;
    const ch = String.fromCodePoint(cp);
    const f = fold(ch);
    for (let k = 0; k < f.length; k++) origin.push(i);
    folded += f;
    i += ch.length;
  }
  origin.push(snippet.length);
  const out: Array<{ start: number; length: number }> = [];
  for (const w of words) {
    for (let at = folded.indexOf(w); at !== -1; at = folded.indexOf(w, at + 1)) {
      const start = origin[at]!;
      const end = origin[at + w.length]!;
      if (end > start) out.push({ start, length: end - start });
    }
  }
  return out.sort((a, b) => a.start - b.start || b.length - a.length);
}

// ── sentences ─────────────────────────────────────────────────────────────────
const CITE_GROUP = /\[(\d+)\]/g;
/** A sentence ends at . ! ? (then closing quotes/brackets and any citations), before whitespace or the end. */
const SENTENCE_END = /[.!?]["')]*(?:\s*\[\d+\])*(?=\s|$)/g;

function splitSentences(summary: string): string[] {
  const parts: string[] = [];
  let from = 0;
  for (const m of summary.matchAll(SENTENCE_END)) {
    const end = m.index! + m[0].length;
    parts.push(summary.slice(from, end));
    from = end;
  }
  parts.push(summary.slice(from));
  return parts.map((p) => p.trim()).filter((p) => p.length > 0);
}

const lowerFirst = (s: string): string => (s.length ? s[0]!.toLowerCase() + s.slice(1) : s);

function abstainFor(text: string, hasSources: boolean): NonNullable<Search['abstain']> {
  const t = text.trim();
  if (t === BRAIN_NOTHING_FOUND) return { reason: 'nothingFound' };
  if (t === BRAIN_COULD_NOT_WRITE) return { reason: 'couldNotWrite' };
  if (t === BRAIN_NOT_ANSWERED) return { reason: 'notAnswered' };
  if (t === '') return { reason: hasSources ? 'notAnswered' : 'nothingFound' };
  return hasSources ? { reason: 'ownWordsOnly', why: lowerFirst(t) } : { reason: 'nothingFound' };
}

export interface MapInput {
  clientSearchId: string;
  query: string;
  /** `raw_content.content_type` per entry id (YouStore.contentTypes); an id that is missing is `unknown`. */
  contentTypes: ReadonlyMap<string, string | null>;
  /** The stored title or subject per entry id (YouStore.storedTitles); an id that is missing falls back to the snippet's first meaningful line. */
  storedTitles?: ReadonlyMap<string, string>;
}

/** The ids of the brain's entry sources the door must look up (the first MAX_SOURCES, as mapped). */
export function entryIds(brain: BrainSearch): string[] {
  return brain.sources.slice(0, MAX_SOURCES).filter((s) => s.kind === 'item').map((s) => s.id);
}

const KIND_BY_BRAIN: Readonly<Record<string, z.infer<typeof SourceKind>>> = { item: 'entry', fact: 'fact', answer: 'answer', saved: 'saved' };

/** What a search row needs of one brain source, whichever route found it (the answer or the fast list). Counts unknowns into `counts`. */
function mapSource(
  s: { kind: string; id: string; date?: string | null; snippet?: string | null },
  input: Pick<MapInput, 'contentTypes' | 'storedTitles'>,
  counts: Pick<SearchCounts, 'unknownSourceKinds' | 'unknownVia'>,
): Omit<Search['sources'][number], 'n' | 'matches'> {
  const mapped = Object.prototype.hasOwnProperty.call(KIND_BY_BRAIN, s.kind) ? KIND_BY_BRAIN[s.kind]! : 'unknown';
  if (mapped === 'unknown') counts.unknownSourceKinds++;
  let via: Via;
  if (mapped === 'entry') {
    via = viaFor(input.contentTypes.get(s.id));
    if (via === 'unknown') counts.unknownVia++;
  } else if (mapped === 'saved') {
    via = 'saved';
  } else {
    via = mapped === 'unknown' ? 'unknown' : 'other';
  }
  const snippet = (s.snippet ?? '').slice(0, MAX_SNIPPET_CHARS);
  const kindLabel = kindLabelFor(mapped, mapped === 'entry' ? input.contentTypes.get(s.id) : null);
  return {
    source: { kind: mapped, id: s.id },
    via,
    ...(typeof s.date === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(s.date) ? { date: s.date } : {}),
    title: titleFor({ stored: mapped === 'entry' ? input.storedTitles?.get(s.id) : null, text: s.snippet, kindLabel }),
    kindLabel,
    snippet,
  };
}

export function mapSearch(brain: BrainSearch, input: MapInput): { search: Search; counts: SearchCounts } {
  const counts: SearchCounts = {
    sources: 0, sentences: 0, outcome: 'found', reason: '', droppedSentences: 0, droppedSources: 0, unknownSourceKinds: 0, unknownVia: 0, dropped: 0,
  };

  const sources: Search['sources'] = brain.sources.slice(0, MAX_SOURCES).map((s) => {
    const mapped = mapSource(s, input, counts);
    return { n: s.n, ...mapped, matches: matchesIn(mapped.snippet, input.query) };
  });
  counts.droppedSources = Math.max(0, brain.sources.length - MAX_SOURCES);
  counts.sources = sources.length;
  const known = new Set(sources.map((s) => s.n));

  let sentences: Search['sentences'] = [];
  let abstain: Search['abstain'] = null;
  if (brain.abstained) {
    abstain = abstainFor(brain.summary, sources.length > 0);
  } else {
    const all = splitSentences(brain.summary).map((raw) => {
      const cites = [...new Set([...raw.matchAll(CITE_GROUP)].map((m) => Number(m[1])))].filter((n) => known.has(n));
      const text = raw.replace(CITE_GROUP, '').replace(/\s+/g, ' ').replace(/\s+([.!?,;:])/g, '$1').trim();
      return { text, cites, sure: 'unknown' as const };
    }).filter((s) => s.text.length > 0);
    sentences = all.slice(0, MAX_SENTENCES);
    counts.droppedSentences = all.length - sentences.length;
    if (sentences.length === 0) abstain = { reason: 'notAnswered' };
  }

  counts.sentences = sentences.length;
  counts.outcome = abstain ? 'abstained' : 'found';
  counts.reason = abstain?.reason ?? '';
  counts.dropped = counts.droppedSentences + counts.unknownSourceKinds + counts.unknownVia;

  return {
    search: {
      id: input.clientSearchId,
      query: input.query,
      outcome: counts.outcome,
      sentences,
      guessCount: 0,
      abstain,
      sources,
    },
    counts,
  };
}

// ── The fast list (Y.live-steps; change 17, F110) ────────────────────────────
/**
 * The brain's `POST /search/sources` (src/routes/search.ts, "~1 s"): the hits of one hybrid search for the
 * question as asked, best first, with no model call. Lenient, as BrainSearch.
 */
export const BrainFound = z.object({
  sources: z.array(z.object({
    kind: z.string(),
    id: z.string(),
    happened_at: z.string().nullish(),
    snippet: z.string().nullish(),
  }).passthrough()).optional().default([]),
}).passthrough();
export type BrainFound = z.infer<typeof BrainFound>;

/**
 * What the door answers while the answer is still being written: the sources found so far, each as a
 * search row without a number (numbers belong to the answer) and without its snippet (the row shows the
 * title). `count` is how many the search returned, at most MAX_SOURCES: a real number, the only one
 * the app may show while waiting.
 */
export const FoundBody = z.object({
  id: z.string().uuid(),
  count: z.number().int().min(0).max(MAX_SOURCES),
  sources: z.array(z.object({
    source: z.object({ kind: SourceKind, id: z.string() }).strict(),
    via: z.enum(VIAS),
    date: z.string().regex(/^\d{4}-\d{2}-\d{2}$/).optional(),
    title: z.string().min(1).max(MAX_TITLE_CHARS),
    kindLabel: z.string().min(1),
  }).strict()).max(MAX_SOURCES),
}).strict();
export type Found = z.infer<typeof FoundBody>;
export const FoundResponse = z.object({ found: FoundBody }).strict();

/** The ids of the fast list's entry sources the door must look up (the first MAX_SOURCES, as mapped). */
export function foundEntryIds(brain: BrainFound): string[] {
  return brain.sources.slice(0, MAX_SOURCES).filter((s) => s.kind === 'item').map((s) => s.id);
}

export function mapFound(brain: BrainFound, input: Pick<MapInput, 'clientSearchId' | 'contentTypes' | 'storedTitles'>): { found: Found; dropped: number } {
  const counts = { unknownSourceKinds: 0, unknownVia: 0 };
  const sources = brain.sources.slice(0, MAX_SOURCES).map((s) => {
    const { snippet: _snippet, ...row } = mapSource({ ...s, date: typeof s.happened_at === 'string' ? s.happened_at.slice(0, 10) : null }, input, counts);
    return { ...row, title: row.title!, kindLabel: row.kindLabel! };
  });
  return { found: { id: input.clientSearchId, count: sources.length, sources }, dropped: counts.unknownSourceKinds + counts.unknownVia };
}
