import { z } from 'zod';
import { SourceRefOut } from '../briefs/map.js';
import { GuessOut } from '../guesses/map.js';

/**
 * Goals (contract 04): the pinned output shapes every goals door answers
 * with, the write bodies the doors accept, and the pure honesty rules
 * (§0.3-§0.4) the doors apply before anything reaches a card.
 *
 * No door is mounted here (BE4.1a / BE4.1b mount them): this file is the
 * contract the doors and the app's decoders are both pinned to, checked
 * against `docs/team/contracts/fixtures/04` by `contract-04-fixtures.test.ts`.
 *
 * Rules kept here, not in the doors, so no client can break them:
 *   - a status, origin, line kind or question kind the contract doesn't name
 *     becomes `unknown` (counted, never shown raw);
 *   - `did` is `tooEarly` for 14 days after a goal is stated; `nothingYet`
 *     only when both counts are 0 and the goal is 14+ days old; never a bar
 *     that reads as zero effort;
 *   - no verdict words, ever: a line carrying one is dropped (counted).
 */

export const GOAL_STATUSES = ['active', 'off', 'faded', 'merged', 'done', 'unknown'] as const;
export type GoalStatus = (typeof GOAL_STATUSES)[number];
export const GOAL_ORIGINS = ['you', 'onboarding', 'question', 'unknown'] as const;
export const LINE_KINDS = ['tooEarly', 'doesMoreThanSays', 'pattern', 'unknown'] as const;
export type LineKind = (typeof LINE_KINDS)[number];
export const CARD_STATES = ['compared', 'tooEarly', 'nothingYet'] as const;
export type CardState = (typeof CARD_STATES)[number];
export const QUESTION_KINDS = ['isThisAGoal', 'stillOnIt', 'unknown'] as const;
export const DID_KINDS = ['calendar', 'entry', 'watched', 'unknown'] as const;
export const ANSWER_OUTCOMES = ['goalCreated', 'declined', 'kept', 'turnedOff'] as const;

/** Days a goal is `tooEarly` after it is stated (§0.4). */
export const TOO_EARLY_DAYS = 14;
const DAY_MS = 24 * 60 * 60 * 1000;

/** The closed verdict list (§0.3). Not extended without a contract change. */
export const VERDICT_WORDS = ['on track', 'behind', 'failing', 'failed', 'great job', 'well done', 'keep it up', 'streak', '%'] as const;

/** The only line texts (BE4.0a's GOAL_LINES): the door builds lines from these, never from a model. */
export const GOAL_LINES = {
  justStarted: "just started. i'll know more in two weeks.",
  daysIn: (n: number) => `${n} days in. i'll know more next week.`,
  doesMoreThanSays: 'you do this more than you mention it.',
} as const;

const DAY = z.string().regex(/^\d{4}-\d{2}-\d{2}$/, 'YYYY-MM-DD');
const COUNT = z.number().int().min(0);
const TITLE = z.string().min(1).max(200);
const DESCRIPTION = z.string().max(2000);
const IdTitle = z.object({ id: z.string().uuid(), title: TITLE }).strict();

// The honesty pairings (§0.3-§0.4, §1-§3) live in the output schemas too, so a
// door that forgets `filterLine` or `cardState` fails its own output check
// instead of shipping a misleading card.
export const RetroLineOut = z.object({
  kind: z.enum(LINE_KINDS),
  text: z.string().min(1).refine((t) => t === t.toLowerCase() && assertNoVerdict(t), 'a line is lowercase and carries no verdict word (§0.3)'),
  sources: z.array(SourceRefOut),
}).strict();

export const GoalCardOut = z.object({
  said: z.object({ count: COUNT }).strict(),
  did: z.discriminatedUnion('state', [
    z.object({ state: z.literal('counted'), count: COUNT }).strict(),
    z.object({ state: z.literal('tooEarly'), daysIn: COUNT, knowMoreOn: DAY }).strict(),
  ]),
  state: z.enum(CARD_STATES),
  line: RetroLineOut.optional(),
  computedAt: z.string().datetime(),
}).strict().superRefine((c, ctx) => {
  const want: CardState = c.did.state === 'tooEarly' ? 'tooEarly' : c.said.count === 0 && c.did.count === 0 ? 'nothingYet' : 'compared';
  if (c.state !== want) ctx.addIssue({ code: 'custom', path: ['state'], message: `said/did make this card ${want} (§0.4)` });
  if (c.line?.kind === 'tooEarly' && c.state !== 'tooEarly') ctx.addIssue({ code: 'custom', path: ['line'], message: 'a tooEarly line only on a tooEarly card' });
  if (c.line?.kind === 'doesMoreThanSays' && !(c.did.state === 'counted' && doesMoreThanSays(c.said.count, c.did.count))) {
    ctx.addIssue({ code: 'custom', path: ['line'], message: 'doesMoreThanSays only when did >= 3 and did >= 2 x said' });
  }
});

export const GoalOut = z.object({
  id: z.string().uuid(),
  title: TITLE,
  description: DESCRIPTION.optional(),
  status: z.enum(GOAL_STATUSES),
  origin: z.enum(GOAL_ORIGINS),
  statedAt: z.string().datetime(),
  endedAt: z.string().datetime().optional(),
  mergedInto: IdTitle.optional(),
  card: GoalCardOut.optional(),
}).strict().superRefine((g, ctx) => {
  const ended = g.status !== 'active' && g.status !== 'unknown';
  if (g.status === 'active' && !g.card) ctx.addIssue({ code: 'custom', path: ['card'], message: 'an active goal has a card (§1)' });
  if (ended && g.card) ctx.addIssue({ code: 'custom', path: ['card'], message: 'an ended goal has no card (§3)' });
  if (ended && !g.endedAt) ctx.addIssue({ code: 'custom', path: ['endedAt'], message: 'an ended goal says when (§1)' });
  // `mergedInto?` (§1): a merged goal may lack it when the target is gone or not the same person's (flows/goals/backend.md).
  if (g.mergedInto && g.status !== 'merged') ctx.addIssue({ code: 'custom', path: ['mergedInto'], message: 'mergedInto only on a merged goal (§1)' });
});

export const GoalQuestionOut = z.object({
  id: z.string().uuid(),
  kind: z.enum(QUESTION_KINDS),
  question: z.string().min(1).endsWith('?').refine(assertNoVerdict, 'a question carries no verdict word (§0.3)'),
  quote: z.object({ text: z.string().min(1), writtenOn: DAY, entryId: z.string().uuid() }).strict().optional(),
  goal: IdTitle.optional(),
  answers: z.tuple([z.literal('yes'), z.literal('notQuite')]),
}).strict().superRefine((q, ctx) => {
  if (q.kind === 'isThisAGoal' && !q.quote) ctx.addIssue({ code: 'custom', path: ['quote'], message: 'isThisAGoal quotes your exact words (§1)' });
  if (q.kind === 'stillOnIt' && !q.goal) ctx.addIssue({ code: 'custom', path: ['goal'], message: 'stillOnIt names the goal it asks about (§1)' });
});

export const DidItemOut = z.object({
  id: z.string().uuid(),
  kind: z.enum(DID_KINDS),
  on: DAY,
  text: z.string().min(1).max(140),
  hours: z.number().min(0).optional(),
  opens: SourceRefOut.optional(),
}).strict();

export const GoalsListOut = z.object({
  goals: z.array(GoalOut).max(50),
  questions: z.array(GoalQuestionOut).max(1),
  ended: z.object({ off: COUNT, faded: COUNT, merged: COUNT, done: COUNT }).strict(),
  asOf: z.string().datetime(),
}).strict();

export const GoalsEndedOut = z.object({ goals: z.array(GoalOut).max(100) }).strict();

export const GoalDetailOut = z.object({
  goal: GoalOut,
  said: z.object({ count: COUNT, firstOn: DAY.optional(), lastOn: DAY.optional() }).strict(),
  didThisWeek: z.object({ hours: z.number().min(0).optional(), items: z.array(DidItemOut).max(20) }).strict(),
  guess: GuessOut.optional(),
}).strict();

/** `POST /v2/goals` and `PATCH /v2/goals/:id` both answer `{ goal }`. */
export const GoalWriteOut = z.object({ goal: GoalOut }).strict();

export const AnswerQuestionOut = z.discriminatedUnion('outcome', [
  z.object({ outcome: z.literal('goalCreated'), goal: GoalOut }).strict(),
  z.object({ outcome: z.literal('declined') }).strict(),
  z.object({ outcome: z.literal('kept'), goal: GoalOut }).strict(),
  z.object({ outcome: z.literal('turnedOff'), goal: GoalOut }).strict(),
]);

// Write bodies (§4, §5).
export const CreateGoalIn = z.object({
  title: z.string().trim().min(1).max(200),
  description: DESCRIPTION.optional(),
  clientGoalId: z.string().uuid(),
  fromOnboarding: z.boolean().optional(),
  quote: z.string().max(500).nullable().optional(),
}).strict();

/** Exactly one of `title` or `active` (§4): a body with both, or neither, is `invalid_request`. */
export const PatchGoalIn = z.union([
  z.object({ title: z.string().trim().min(1).max(200) }).strict(),
  z.object({ active: z.boolean() }).strict(),
]);

export const AnswerQuestionIn = z.object({ answer: z.enum(['yes', 'notQuite']) }).strict();

export type Goal = z.infer<typeof GoalOut>;
export type GoalCard = z.infer<typeof GoalCardOut>;
export type RetroLine = z.infer<typeof RetroLineOut>;

/** An out-param the doors log: how many things the contract couldn't name. */
export interface Counter { count: number }

const BRAIN_STATUS = new Map<string, GoalStatus>([['active', 'active'], ['quit', 'off'], ['expired', 'faded'], ['merged', 'merged'], ['achieved', 'done']]);

/** The brain's `goals.status` as the contract names it; anything else (a prototype key too) is `unknown`, counted, never shown raw. */
export function mapStatus(brainStatus: string, unknown?: Counter): GoalStatus {
  const s = BRAIN_STATUS.get(brainStatus);
  if (s) return s;
  if (unknown) unknown.count += 1;
  return 'unknown';
}

const ms = (t: string | Date | number): number => (t instanceof Date ? t.getTime() : typeof t === 'number' ? t : Date.parse(t));

/** Whole days since the goal was stated (never negative: a clock that runs behind reads as day 0). */
export function daysSince(statedAt: string | Date | number, now: string | Date | number): number {
  return Math.max(0, Math.floor((ms(now) - ms(statedAt)) / DAY_MS));
}

/**
 * What the card shows (§0.4, §3): `tooEarly` for the first 14 days whatever
 * the counts; `nothingYet` only when both counts are 0 and the goal is 14+
 * days old; otherwise the two bars compare. Never a bar that reads as zero
 * effort.
 */
export function cardState(a: { said: number; did: number; statedAt: string | Date | number; now: string | Date | number }): CardState {
  if (daysSince(a.statedAt, a.now) < TOO_EARLY_DAYS) return 'tooEarly';
  if (a.said === 0 && a.did === 0) return 'nothingYet';
  return 'compared';
}

/** The local calendar day (`YYYY-MM-DD`) of an instant in the person's zone; an unknown zone reads as UTC. */
export function localDay(iso: string | Date | number, timeZone: string | null | undefined): string {
  const d = new Date(ms(iso));
  const parts = (zone: string) => new Intl.DateTimeFormat('en-CA', { timeZone: zone, year: 'numeric', month: '2-digit', day: '2-digit' }).formatToParts(d);
  let p: Intl.DateTimeFormatPart[];
  try {
    p = parts(timeZone || 'UTC');
  } catch {
    p = parts('UTC');
  }
  const get = (type: string) => p.find((x) => x.type === type)?.value ?? '';
  return `${get('year')}-${get('month')}-${get('day')}`;
}

/** The `tooEarly` did fields: days counted so far and the day (in the person's zone) Retro will know more. */
export function tooEarlyFields(statedAt: string | Date | number, now: string | Date | number, timeZone: string | null | undefined): { daysIn: number; knowMoreOn: string } {
  return { daysIn: daysSince(statedAt, now), knowMoreOn: localDay(ms(statedAt) + TOO_EARLY_DAYS * DAY_MS, timeZone) };
}

/** The too-early line text for a day count (0-6 "just started", 7-13 "<n> days in"). */
export function tooEarlyLine(daysIn: number): string {
  return daysIn < 7 ? GOAL_LINES.justStarted : GOAL_LINES.daysIn(daysIn);
}

/** The arithmetic behind "you do this more than you mention it": did >= 3 and did >= 2 x said. */
export function doesMoreThanSays(said: number, did: number): boolean {
  return did >= 3 && did >= 2 * said;
}

/** True when the text carries none of the closed verdict list (§0.3), case-insensitive. */
export function assertNoVerdict(text: string): boolean {
  const t = text.toLowerCase();
  return !VERDICT_WORDS.some((w) => t.includes(w));
}

/** The kinds a card may show (§0.5): `unknown` stays in the output enum for decoders, never passes the door. */
export const EARNED_LINE_KINDS = ['tooEarly', 'doesMoreThanSays', 'pattern'] as const satisfies readonly LineKind[];

/**
 * A line the card may show, or null when it must not: a kind outside the
 * three earned kinds (`unknown` included), a verdict word in the text, or a
 * text that is not lowercase (the same rule `RetroLineOut` enforces, so the
 * filter and the output check agree). Dropped lines are counted, never rewritten.
 */
export function filterLine(line: { kind: string; text: string; sources?: RetroLine['sources'] }, dropped?: Counter): RetroLine | null {
  if (!(EARNED_LINE_KINDS as readonly string[]).includes(line.kind) || line.text !== line.text.toLowerCase() || !assertNoVerdict(line.text)) {
    if (dropped) dropped.count += 1;
    return null;
  }
  return { kind: line.kind as LineKind, text: line.text, sources: line.sources ?? [] };
}
