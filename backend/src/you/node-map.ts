import { z } from 'zod';
import { SURENESS } from '../entries/took.js';
import { QUESTIONS_YOU } from './questions-you.js';
import { Evidence, MAX_TEXT_CHARS, viaFor, type Via } from './portrait-map.js';

/**
 * One belief and your yes or no on it (contract 05 §3; BE5.node). The brain's
 * claim read (`GET /claims/:userId/:kind/:id`) mapped to the node YO-4 draws.
 * Pure: no clock, no store. The counts it returns are asserted in unit tests;
 * the door log carries `dropped` only (the kit's closed field list).
 */

const UUID = z.string().uuid();
const NAME_CHARS = 40;
export const MAX_NODE_EVIDENCE = 20;

// ── What the brain answers (contract of the separate brain bite) ─────────────

export const BrainClaim = z.object({
  claim: z.object({
    kind: z.enum(['fact', 'answer']),
    id: UUID,
    text: z.string(),
    confidence: z.number(),
    sources: z.number().int().min(0),
    movedAt: z.string().nullable(),
    confirmed: z.boolean(),
    register: z.string().nullable().optional(),
    question: z.string().nullable().optional(),
    questionId: z.number().int().nullable().optional(),
  }).passthrough(),
  evidence: z.array(z.object({
    kind: z.enum(['raw_content', 'source_item']),
    id: UUID,
    contentType: z.string().nullable(),
    at: z.string().nullable(),
    excerpt: z.string().nullable(),
    stance: z.enum(['supports', 'contradicts', 'unknown']),
  }).passthrough()),
  total: z.number().int().min(0),
}).passthrough();
export type BrainClaim = z.infer<typeof BrainClaim>;

// ── What the door answers (contract 05 §3, every node kind) ──────────────────

export const NodeRef = z.object({ kind: z.enum(['person', 'theme', 'goal', 'unknown']), id: UUID }).strict();
const ClaimRef = z.object({ kind: z.enum(['fact', 'answer', 'pattern']), id: UUID }).strict();
const NodeClaim = z.object({
  ref: ClaimRef,
  text: z.string().max(MAX_TEXT_CHARS),
  sureness: z.enum(SURENESS.map((s) => s.label) as [string, ...string[]]),
  isGuess: z.boolean(),
  sourceCount: z.number().int().min(0),
  movedAt: z.string().optional(),
  confirmed: z.boolean(),
  canConfirm: z.boolean(),
}).strict();
const SamePersonQuestion = z.object({
  id: UUID,
  kind: z.literal('samePerson'),
  inYourWriting: z.string(),
  inYourContacts: z.string(),
  writingRef: NodeRef.optional(),
  contactRef: NodeRef.optional(),
}).strict();

export const Node = z.object({
  ref: NodeRef,
  kindLabel: z.enum(['person', 'theme', 'goal', 'belief']),
  name: z.string().max(NAME_CHARS),
  claim: NodeClaim.nullable(),
  // People only: absent for a belief, theme or goal.
  mentions: z.number().int().min(0).optional(),
  evidence: z.array(Evidence).max(MAX_NODE_EVIDENCE),
  evidenceTotal: z.number().int().min(0),
  linked: z.array(z.object({ ref: NodeRef, label: z.string() }).strict()).max(8),
  question: SamePersonQuestion.nullable(),
}).strict();
export type Node = z.infer<typeof Node>;

export const NodeResponse = z.object({ node: Node }).strict();
export type NodeResponse = z.infer<typeof NodeResponse>;

/** The body of POST /v2/you/claims/:kind/:id/verdict (path fields are merged in by the door kit). */
export const VerdictBody = z.discriminatedUnion('verdict', [
  z.object({ verdict: z.literal('stillTrue') }).strict(),
  z.object({
    verdict: z.literal('notRight'),
    // Trimmed; an empty note is no note.
    note: z.string().trim().max(2000).optional().transform((s) => (s ? s : undefined)),
  }).strict(),
]);
export type VerdictBody = z.infer<typeof VerdictBody>;

export const VerdictResponse = z.object({ confirmed: z.boolean(), rejected: z.boolean() }).strict();
export type VerdictResponse = z.infer<typeof VerdictResponse>;

export interface NodeCounts {
  evidence: number;
  shown: number;
  /** Evidence rows whose source kind is unknown (a `source_item`). */
  unknownSource: number;
  /** Evidence rows whose content type the via table lacks. */
  unknownVia: number;
  /** Rows with an unknown source kind or via, counted once: the one number the log carries. */
  dropped: number;
}

// ── The mapping ──────────────────────────────────────────────────────────────

const cut = (text: string, max: number): string => {
  const chars = Array.from(text);
  return chars.length <= max ? text : chars.slice(0, max).join('');
};

/** At most `max` characters, cut at a word when the cut would fall inside one. */
function cutAtWord(text: string, max: number): string {
  const chars = Array.from(text.trim());
  if (chars.length <= max) return chars.join('');
  let head = chars.slice(0, max);
  if (!/\s/.test(chars[max]!)) {
    const space = head.map((c) => /\s/.test(c)).lastIndexOf(true);
    if (space > 0) head = head.slice(0, space);
  }
  return head.join('').trimEnd();
}

const lowerFirst = (s: string): string => {
  const [first = '', ...rest] = Array.from(s.trim());
  return first.toLowerCase() + rest.join('');
};

/** The header's second word: an answer's question line, else the brain's question; a fact's first words. */
function nameFor(claim: BrainClaim['claim']): string {
  if (claim.kind === 'fact') return cut(claim.text.trim(), NAME_CHARS).trimEnd();
  const line = claim.questionId != null ? QUESTIONS_YOU[claim.questionId] : undefined;
  const base = line ?? lowerFirst(claim.question ?? '');
  return cutAtWord(base.replace(/\?+$/, ''), NAME_CHARS);
}

function utcDay(at: string | null): string | undefined {
  if (at === null) return undefined;
  const t = Date.parse(at);
  return Number.isNaN(t) ? undefined : new Date(t).toISOString().slice(0, 10);
}

function isoOrUndefined(at: string | null): string | undefined {
  if (at === null) return undefined;
  const t = Date.parse(at);
  return Number.isNaN(t) ? undefined : new Date(t).toISOString();
}

export function mapNode(brain: BrainClaim): { node: Node; counts: NodeCounts } {
  const { claim } = brain;
  const counts: NodeCounts = { evidence: brain.evidence.length, shown: 0, unknownSource: 0, unknownVia: 0, dropped: 0 };
  const evidence: Node['evidence'] = [];
  for (const row of brain.evidence.slice(0, MAX_NODE_EVIDENCE)) {
    const known = row.kind === 'raw_content';
    const via: Via = known ? viaFor(row.contentType) : 'unknown';
    if (!known) counts.unknownSource++;
    else if (via === 'unknown') counts.unknownVia++;
    if (!known || via === 'unknown') counts.dropped++;
    const date = utcDay(row.at);
    evidence.push({
      source: { kind: known ? 'entry' : 'unknown', id: row.id },
      via,
      ...(date ? { date } : {}),
      excerpt: cut(row.excerpt ?? '', MAX_TEXT_CHARS),
      stance: row.stance,
    });
  }
  counts.shown = evidence.length;
  const movedAt = claim.movedAt === null ? undefined : isoOrUndefined(claim.movedAt);
  const sureness = (SURENESS.find((level) => claim.confidence < level.below) ?? SURENESS[SURENESS.length - 1]!).label;
  const node: Node = {
    ref: { kind: 'unknown', id: claim.id },
    kindLabel: 'belief',
    name: nameFor(claim),
    claim: {
      ref: { kind: claim.kind, id: claim.id },
      text: cut(claim.text, MAX_TEXT_CHARS),
      sureness,
      isGuess: claim.register === 'asked',
      sourceCount: claim.sources,
      ...(movedAt ? { movedAt } : {}),
      confirmed: claim.confirmed,
      canConfirm: true,
    },
    evidence,
    evidenceTotal: brain.total,
    linked: [],
    question: null,
  };
  return { node, counts };
}
