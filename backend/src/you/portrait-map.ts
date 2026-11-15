import { z } from 'zod';

/**
 * The portrait map (BE5.know; contract 05 §4): the brain's
 * `GET /portrait/:userId` answer (Retrospect-agent src/brain/portrait-read.ts,
 * #153) shaped to `{ portrait: { builtAt, sections, empty } }`. Pure: no I/O,
 * no clock, no model.
 *
 * Each line carries the contract's `text` and `ref`, plus two add-only fields
 * the brain was built to give (scope decision 2): `at` (when it was said) and
 * `evidence` (what it rests on, contract 05 §1's `Evidence`). The excerpts are
 * the person's own words: they go in the response and nowhere else. The
 * `counts` beside the portrait are numbers only, for the door's log line.
 *
 * `sections` holds only slots with at least one line, in PORTRAIT_SLOTS order;
 * `empty` lists every other known slot in that order, so the two always
 * partition the seven. A slot name the table does not know comes through as
 * `unknown` (kept, counted, never in `empty`).
 */

/** The contract's slot names, in the order the app draws them (contract 05 §4). */
export const PORTRAIT_SLOTS = ['goals', 'state', 'tensions', 'people', 'threads', 'selfTalk', 'changed'] as const;
export type PortraitSlotName = (typeof PORTRAIT_SLOTS)[number];

/** The brain's slot names (its PORTRAIT_SLOTS) to the contract's. */
export const BRAIN_SLOT_NAMES: Readonly<Record<string, PortraitSlotName>> = {
  current_goals: 'goals',
  current_state: 'state',
  live_tensions: 'tensions',
  significant_people: 'people',
  open_threads: 'threads',
  self_talk_now: 'selfTalk',
  what_changed: 'changed',
};

export function slotNameFor(brainSlot: string): PortraitSlotName | 'unknown' {
  return Object.prototype.hasOwnProperty.call(BRAIN_SLOT_NAMES, brainSlot) ? BRAIN_SLOT_NAMES[brainSlot]! : 'unknown';
}

/** Contract 05 §1's `Via`. */
export const VIAS = ['journal', 'voice', 'conversation', 'calendar', 'mail', 'health', 'document', 'saved', 'listening', 'other', 'unknown'] as const;
export type Via = (typeof VIAS)[number];

/**
 * The brain's `raw_content.content_type` to the contract's `Via`: BE5.ask's
 * closed table (whichever of search-map.ts / portrait-map.ts lands first holds
 * it; the other imports it). Anything unlisted, including null, is `unknown`.
 */
const VIA_BY_CONTENT_TYPE: Readonly<Record<string, Via>> = {
  text_entry: 'journal',
  journal_entry: 'journal',
  voice_recording: 'voice',
  voice_journal: 'voice',
  video_entry: 'voice',
  conversation: 'conversation',
  calendar: 'calendar',
  google_calendar: 'calendar',
  healthkit: 'health',
  // Y.source-names (F102): a connected or uploaded document and mail are not `unknown`.
  google_docs: 'document',
  document: 'document',
  file_upload: 'document',
  upload: 'document',
  resume: 'document',
  gmail: 'mail',
  shared_link: 'saved',
  link: 'saved',
  reference: 'saved',
  twitter_bookmarks: 'saved',
  onboarding_profile: 'other',
  self: 'other',
  contacts: 'other',
  photos: 'other',
  apple_music: 'other',
  screen_time: 'other',
};

export function viaFor(contentType: string | null | undefined): Via {
  if (typeof contentType !== 'string') return 'unknown';
  return Object.prototype.hasOwnProperty.call(VIA_BY_CONTENT_TYPE, contentType) ? VIA_BY_CONTENT_TYPE[contentType]! : 'unknown';
}

/** The brain's caps (portrait.ts MAX lines per block; portrait-read.ts MAX_SOURCES_PER_ITEM) and the contract's text length. */
export const MAX_LINES_PER_SECTION = 6;
export const MAX_EVIDENCE_PER_LINE = 5;
export const MAX_TEXT_CHARS = 280;

// ── What the brain answers ────────────────────────────────────────────────────

/** One source of a line (portrait-read.ts `Source`). Lenient: the door maps, it does not refuse. */
export const BrainSource = z.object({
  kind: z.string(),
  id: z.string(),
  contentType: z.string().nullable().optional(),
  at: z.string().nullable().optional(),
  excerpt: z.string().nullable().optional(),
}).passthrough();
export type BrainSource = z.infer<typeof BrainSource>;

export const BrainItem = z.object({
  kind: z.string(),
  id: z.string(),
  text: z.string(),
  at: z.string().nullable().optional(),
  sources: z.array(BrainSource).optional(),
}).passthrough();
export type BrainItem = z.infer<typeof BrainItem>;

export const BrainSlot = z.object({
  slot: z.string().optional(),
  populated: z.boolean().optional(),
  items: z.array(BrainItem).optional(),
}).passthrough();

/** `{ builtAt, slots: Record<PortraitSlot, { slot, populated, items }>, emptySlots }`; `emptySlots` is advisory (the items decide). */
export const BrainPortrait = z.object({
  builtAt: z.string(),
  slots: z.record(z.string(), BrainSlot),
  emptySlots: z.array(z.string()).optional(),
}).passthrough();
export type BrainPortrait = z.infer<typeof BrainPortrait>;

// ── What the door answers (contract 05 §4, plus `at` and `evidence`) ──────────

const UUID = z.string().uuid();
/** NodeKind ∪ ClaimKind (contract 05 §1): a fact line is a ClaimRef, a pattern line a theme NodeRef, people are person NodeRefs (BE5.2a). */
export const LineRef = z.object({ kind: z.enum(['person', 'theme', 'goal', 'fact', 'answer', 'pattern', 'unknown']), id: UUID }).strict();

export const Evidence = z.object({
  source: z.object({ kind: z.enum(['entry', 'fact', 'answer', 'pattern', 'saved', 'turn', 'unknown']), id: UUID, label: z.string().optional() }).strict(),
  via: z.enum(VIAS),
  date: z.string().regex(/^\d{4}-\d{2}-\d{2}$/).optional(),
  excerpt: z.string().max(MAX_TEXT_CHARS),
  stance: z.enum(['supports', 'contradicts', 'unknown']),
}).strict();
export type Evidence = z.infer<typeof Evidence>;

export const PortraitLine = z.object({
  text: z.string().min(1).max(MAX_TEXT_CHARS),
  ref: LineRef.optional(),
  at: z.string().optional(),
  // Absent in the contract's target fixture (portrait.json): decodes as none.
  evidence: z.array(Evidence).max(MAX_EVIDENCE_PER_LINE).default([]),
}).strict();
export type PortraitLine = z.infer<typeof PortraitLine>;

export const PortraitSection = z.object({
  slot: z.enum([...PORTRAIT_SLOTS, 'unknown']),
  lines: z.array(PortraitLine).min(1).max(MAX_LINES_PER_SECTION),
}).strict();

export const Portrait = z.object({
  builtAt: z.string(),
  sections: z.array(PortraitSection),
  empty: z.array(z.enum(PORTRAIT_SLOTS)),
}).strict();
export type Portrait = z.infer<typeof Portrait>;

export const PortraitResponse = z.object({ portrait: Portrait }).strict();
export type PortraitResponse = z.infer<typeof PortraitResponse>;

/** Numbers only (contract 05 §1 "content never leaves the response"). */
export interface PortraitCounts {
  sections: number;
  lines: number;
  evidence: number;
  empty: number;
  /** Lines over the 6-line cap, sources over the 5-source cap, and lines with no text: left out of the answer. */
  dropped: number;
  unknownSlots: number;
  unknownVia: number;
  unknownSourceKinds: number;
  /** Lines kept with no ref (a kind the contract has no name for). */
  noRef: number;
}

// ── The map ───────────────────────────────────────────────────────────────────

/**
 * At most MAX_TEXT_CHARS UTF-16 units (what the schema's `max` and the app's
 * `count` agree on), cut on code points: a surrogate pair (an emoji) that would
 * straddle the limit is left out whole, so the answer never carries a lone
 * surrogate, which `res.json` would send as a `\ud83d` escape that the app's
 * decoder can refuse (and with it the whole portrait).
 */
const cut = (text: string): string => {
  if (text.length <= MAX_TEXT_CHARS) return text;
  let out = '';
  for (const point of Array.from(text)) {
    if (out.length + point.length > MAX_TEXT_CHARS) break;
    out += point;
  }
  return out;
};

/** A string the brain gave as a date, when it parses; `at` is kept as given, `date` is its UTC day. */
const parsesAsDate = (value: unknown): value is string => typeof value === 'string' && value.length > 0 && !Number.isNaN(Date.parse(value));
const utcDay = (iso: string) => new Date(iso).toISOString().slice(0, 10);

function mapEvidence(source: BrainSource, counts: PortraitCounts): Evidence {
  let kind: Evidence['source']['kind'];
  let via: Via;
  if (source.kind === 'raw_content') {
    kind = 'entry';
    via = viaFor(source.contentType);
    if (via === 'unknown') counts.unknownVia++;
  } else {
    // `source_item` (an integration row; nothing opens it yet) and anything newer: the contract's unknown.
    kind = 'unknown';
    via = 'unknown';
    counts.unknownSourceKinds++;
  }
  return {
    source: { kind, id: source.id },
    via,
    ...(parsesAsDate(source.at) ? { date: utcDay(source.at) } : {}),
    excerpt: cut(source.excerpt ?? ''),
    stance: 'supports',
  };
}

function mapLine(item: BrainItem, counts: PortraitCounts): PortraitLine | null {
  const text = cut(item.text);
  if (text.trim().length === 0) return null;
  const line: PortraitLine = { text, evidence: [] };
  if (item.kind === 'fact') line.ref = { kind: 'fact', id: item.id };
  else if (item.kind === 'pattern') line.ref = { kind: 'theme', id: item.id };
  else counts.noRef++;
  if (parsesAsDate(item.at)) line.at = item.at;
  const sources = item.sources ?? [];
  if (sources.length > MAX_EVIDENCE_PER_LINE) counts.dropped += sources.length - MAX_EVIDENCE_PER_LINE;
  line.evidence = sources.slice(0, MAX_EVIDENCE_PER_LINE).map((s) => mapEvidence(s, counts));
  counts.evidence += line.evidence.length;
  return line;
}

function mapLines(items: BrainItem[], counts: PortraitCounts): PortraitLine[] {
  const lines: PortraitLine[] = [];
  for (const item of items) {
    if (lines.length >= MAX_LINES_PER_SECTION) {
      counts.dropped++;
      continue;
    }
    const line = mapLine(item, counts);
    if (line) lines.push(line);
    else counts.dropped++;
  }
  return lines;
}

/** The brain's answer as the contract's portrait, with the counts for the log. */
export function mapPortrait(brain: BrainPortrait): { portrait: Portrait; counts: PortraitCounts } {
  const counts: PortraitCounts = { sections: 0, lines: 0, evidence: 0, empty: 0, dropped: 0, unknownSlots: 0, unknownVia: 0, unknownSourceKinds: 0, noRef: 0 };
  const lined = new Map<string, PortraitLine[]>();
  for (const [brainSlot, slot] of Object.entries(brain.slots)) {
    if (slot.populated !== true) continue;
    const lines = mapLines(slot.items ?? [], counts);
    if (lines.length > 0) lined.set(brainSlot, lines);
  }

  const sections: Portrait['sections'] = [];
  const empty: Portrait['empty'] = [];
  // The seven, in the contract's order: a section when it has lines, else empty.
  for (const name of PORTRAIT_SLOTS) {
    const brainSlot = Object.keys(BRAIN_SLOT_NAMES).find((k) => BRAIN_SLOT_NAMES[k] === name)!;
    const lines = lined.get(brainSlot);
    if (lines) sections.push({ slot: name, lines });
    else empty.push(name);
  }
  // Then anything the table does not name, as `unknown`, in the brain's order: visible, never dropped.
  for (const [brainSlot, lines] of lined) {
    if (slotNameFor(brainSlot) !== 'unknown') continue;
    counts.unknownSlots++;
    sections.push({ slot: 'unknown', lines });
  }

  counts.sections = sections.length;
  counts.lines = sections.reduce((n, s) => n + s.lines.length, 0);
  counts.empty = empty.length;
  return { portrait: { builtAt: brain.builtAt, sections, empty }, counts };
}
