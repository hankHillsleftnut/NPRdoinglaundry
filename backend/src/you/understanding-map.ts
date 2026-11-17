import { z } from 'zod';
import { SURENESS } from '../entries/took.js';
import { QUESTIONS_YOU } from './questions-you.js';

/** Contract 05 §7: pure read mapping. Content stays in the response; counts are numbers only. */
export const UNDERSTANDING_DOMAINS = ['who', 'want', 'do', 'attention', 'people', 'how', 'in_the_way', 'speak'] as const;
const AREA_IDS = ['who', 'want', 'do', 'attention', 'people', 'how', 'inTheWay', 'speak', 'unknown'] as const;
const MAX_ANSWERS = 12;
const MAX_ANSWER_CHARS = 280;
/** The welcome letter (F345): the brain writes at most two paragraphs and about 560 characters in all (brain src/understanding/letter.ts). */
const MAX_LETTER_PARAGRAPHS = 2;
const MAX_LETTER_PARAGRAPH_CHARS = 600;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export const BrainUnderstanding = z.object({
  userId: z.string().uuid(),
  asOf: z.string(),
  answers: z.array(z.object({
    kind: z.literal('answer'), id: z.string().uuid(), questionId: z.number().int(), question: z.string(),
    domainId: z.string(), answer: z.string(), confidence: z.number().min(0).max(1),
    sources: z.number().int().nonnegative(), confirmed: z.boolean(), register: z.enum(['stated', 'asked']),
    lastMovedAt: z.string().nullable(),
  }).passthrough()),
  silent: z.array(z.object({ domainId: z.string(), label: z.string() }).passthrough()),
  // These read-contract fields are deliberately not mapped by this door.
  patterns: z.array(z.unknown()), whys: z.array(z.unknown()), goals: z.array(z.unknown()),
  shifts: z.array(z.unknown()), time: z.unknown(),
  // AnswerMove (retrospect-agent src/understanding/answer-moves.ts): before/after are confidences, 0..1, never text.
  moves: z.object({
    since: z.string().nullable().optional(),
    items: z.array(z.object({
      answerId: z.string().uuid(), questionId: z.number().int(), before: z.number().nullable(), after: z.number(),
      isNew: z.boolean(), newSupporting: z.number().int().nonnegative(), newContradicting: z.number().int().nonnegative(),
      evidenceIds: z.array(z.string().uuid()),
    }).passthrough()),
  }).passthrough(),
  // The welcome letter (F345; brain PR #173). Read by hand in mapLetter: a brain that sends none, or a letter
  // of the wrong shape, gives an empty letter and never fails the whole read.
  letter: z.unknown().optional(),
}).passthrough();
export type BrainUnderstanding = z.infer<typeof BrainUnderstanding>;

const AnswerRow = z.object({
  id: z.string().uuid(), questionId: z.number().int(), question: z.string(), answer: z.string().max(MAX_ANSWER_CHARS),
  sureness: z.enum(['just a hunch', 'fairly sure', 'very sure', 'unknown']),
  dots: z.union([z.literal(1), z.literal(2), z.literal(3), z.literal(4)]),
  isGuess: z.boolean(), sourceCount: z.number().int().nonnegative(), confirmed: z.boolean(), movedThisWeek: z.boolean(),
}).strict();
export const Understanding = z.object({
  asOf: z.string(),
  moved: z.object({ since: z.string().nullable(), answersChanged: z.number().int().nonnegative() }).strict(),
  areas: z.array(z.object({ id: z.enum(AREA_IDS), silent: z.boolean(), answers: z.array(AnswerRow).max(MAX_ANSWERS) }).strict()).min(8).max(9),
  // The welcome card's short letter (F345): at most two paragraphs, nothing said twice, written by the brain
  // without a model. Always present; `paragraphs: []` when nothing is known yet or the brain sent none.
  letter: z.object({
    paragraphs: z.array(z.string().min(1).max(MAX_LETTER_PARAGRAPH_CHARS)).max(MAX_LETTER_PARAGRAPHS),
    answerIds: z.array(z.string().uuid()).max(MAX_ANSWERS * 3),
  }).strict(),
}).strict();
export type Understanding = z.infer<typeof Understanding>;
export const UnderstandingResponse = z.object({ understanding: Understanding }).strict();
export type UnderstandingResponse = z.infer<typeof UnderstandingResponse>;

export interface UnderstandingCounts {
  areas: number;
  silent: number;
  answers: number;
  guesses: number;
  moved: number;
  dropped: number;
  silentWithAnswers: number;
  unknownDomains: number;
  unknownQuestions: number;
  /** Paragraphs in the welcome letter, 0 to 2. */
  letterParagraphs: number;
}

/** Cut without leaving half of a surrogate pair at the response's character limit. */
function cut(text: string, max: number = MAX_ANSWER_CHARS): string {
  let result = '';
  for (const point of text) {
    if (result.length + point.length > max) break;
    result += point;
  }
  return result;
}

/**
 * The brain's `letter { paragraphs, answerIds }` as the app gets it (F345): text paragraphs only, trimmed,
 * empty ones dropped, at most two, each cut to the limit; ids that are uuids, once each. Anything else
 * (no letter, an older brain, a wrong shape) is the empty letter. No answers means no ids.
 * With `shown` (the answers this response carries), only those ids are kept: an id the app cannot open
 * is never handed to it (review of PR #412, L3).
 */
export function mapLetter(raw: unknown, shown?: ReadonlySet<string>): Understanding['letter'] {
  const letter = (raw && typeof raw === 'object' && !Array.isArray(raw) ? raw : {}) as { paragraphs?: unknown; answerIds?: unknown };
  const paragraphs = (Array.isArray(letter.paragraphs) ? letter.paragraphs : [])
    .flatMap((p) => (typeof p === 'string' && p.trim() ? [cut(p.trim(), MAX_LETTER_PARAGRAPH_CHARS)] : []))
    .slice(0, MAX_LETTER_PARAGRAPHS);
  if (paragraphs.length === 0) return { paragraphs: [], answerIds: [] };
  const ids = (Array.isArray(letter.answerIds) ? letter.answerIds : []).filter((id): id is string => typeof id === 'string' && UUID.test(id) && (!shown || shown.has(id)));
  return { paragraphs, answerIds: [...new Set(ids)].slice(0, MAX_ANSWERS * 3) };
}

export function mapUnderstanding(brain: BrainUnderstanding): { understanding: Understanding; counts: UnderstandingCounts } {
  const counts: UnderstandingCounts = { areas: 0, silent: 0, answers: 0, guesses: 0, moved: 0, dropped: 0, silentWithAnswers: 0, unknownDomains: 0, unknownQuestions: 0, letterParagraphs: 0 };
  const silent = new Set(brain.silent.map((s) => s.domainId));
  const moved = new Set(brain.moves.items.map((m) => m.answerId));
  const grouped = new Map<string, BrainUnderstanding['answers']>();
  for (const answer of brain.answers) {
    const known = (UNDERSTANDING_DOMAINS as readonly string[]).includes(answer.domainId);
    const domain = known ? answer.domainId : 'unknown';
    if (!known) counts.unknownDomains++;
    const rows = grouped.get(domain) ?? [];
    rows.push(answer);
    grouped.set(domain, rows);
  }
  const domains: string[] = [...UNDERSTANDING_DOMAINS];
  if (grouped.has('unknown')) domains.push('unknown');
  const areas: Understanding['areas'] = domains.map((domain) => {
    const rows = [...(grouped.get(domain) ?? [])].sort((a, b) => a.questionId - b.questionId);
    // Unknown domains share a visible fallback area; their rows are never hidden by an unknown silence label.
    const isSilent = domain !== 'unknown' && silent.has(domain);
    if (isSilent) {
      counts.silent++;
      counts.silentWithAnswers += rows.length;
      counts.dropped += rows.length;
    } else counts.dropped += Math.max(0, rows.length - MAX_ANSWERS);
    const answers = (isSilent ? [] : rows.slice(0, MAX_ANSWERS)).map((row) => {
      const known = Object.prototype.hasOwnProperty.call(QUESTIONS_YOU, row.questionId);
      if (!known) counts.unknownQuestions++;
      const isGuess = row.register === 'asked';
      const movedThisWeek = moved.has(row.id);
      counts.answers++;
      if (isGuess) counts.guesses++;
      if (movedThisWeek) counts.moved++;
      return {
        id: row.id, questionId: row.questionId,
        question: known ? QUESTIONS_YOU[row.questionId]! : row.question.charAt(0).toLowerCase() + row.question.slice(1),
        answer: cut(row.answer), sureness: SURENESS.find((level) => row.confidence < level.below)!.label,
        dots: (row.confidence < 0.25 ? 1 : row.confidence < 0.5 ? 2 : row.confidence < 0.8 ? 3 : 4) as 1 | 2 | 3 | 4,
        isGuess, sourceCount: row.sources, confirmed: row.confirmed, movedThisWeek,
      };
    });
    return { id: (domain === 'in_the_way' ? 'inTheWay' : domain) as Understanding['areas'][number]['id'], silent: isSilent, answers };
  });
  counts.areas = areas.length;
  const letter = mapLetter(brain.letter, new Set(areas.flatMap((area) => area.answers.map((a) => a.id))));
  counts.letterParagraphs = letter.paragraphs.length;
  return { understanding: { asOf: brain.asOf, moved: { since: brain.moves.since?.slice(0, 10) ?? null, answersChanged: brain.moves.since ? brain.moves.items.length : 0 }, areas, letter }, counts };
}
