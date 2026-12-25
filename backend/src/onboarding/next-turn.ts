import { z } from 'zod';
import { listedFor } from '../sources/connect.js';
import { MAX_ANSWER_UNITS } from './profile.js';

/**
 * POST /v2/onboarding/next-turn: the conversation so far goes in, the one next thing Retro says comes out.
 * The brain decides (agent POST /onboarding/next-turn, src/story/next-question.ts): a couple of easy
 * questions, then connecting a source, then questions only this person could be asked. This door says who is
 * asking, checks both shapes, and passes them through. It stores nothing and logs no words.
 *
 * Off for everyone unless the switch below names them. Off, the answer is `not_found`, the same answer the
 * app gets while the brain's own switch (ONBOARDING_NEXT_QUESTION) is off, so the app has one thing to
 * handle: ask its built-in questions.
 */
export const NEXT_TURN_SWITCH = 'ONBOARDING_NEXT_TURN';

/**
 * Who may be asked the brain's questions, read at call time:
 *   ONBOARDING_NEXT_TURN_USERS  user ids, comma-separated: those people only (one phone first);
 *   ONBOARDING_NEXT_TURN=true   everyone past the invite gate.
 */
export function nextTurnAllowed(userId: string, env: NodeJS.ProcessEnv = process.env): boolean {
  return env[NEXT_TURN_SWITCH] === 'true' || listedFor(NEXT_TURN_SWITCH, userId, env);
}

/** The brain gives its model 9 s and reads the person's evidence first; past this the app asks a built-in question. */
export const NEXT_TURN_TIMEOUT_MS = 12_000;
/** The brain's own limit on turns (12 questions, their answers, skips and read-backs fit well inside it). */
export const MAX_TURNS = 80;
/** All the turns together: twelve answers of the longest kind and the questions fit; it bounds what one call can cost. */
export const MAX_CONVERSATION_UNITS = 120_000;
const MAX_ID_UNITS = 200;
/** A `check` reads the person's words back, and a language without spaces has no short "first 25 words". */
const MAX_SAY_UNITS = MAX_ANSWER_UNITS + 200;

/** Postgres can't store a NUL or half an emoji, so the brain could never keep such an answer: refused here, as the answers door does. */
const storable = (s: string) => !s.includes('\u0000') && !/[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]/.test(s);
const Id = z.string().min(1).max(MAX_ID_UNITS).refine(storable);

const Turn = z.object({
  role: z.enum(['retro', 'person']),
  text: z.string().max(MAX_ANSWER_UNITS).refine(storable),
  /** On Retro's turns: the id it came with, sent back so the brain knows what was already asked. */
  questionId: Id.optional(),
  outcome: z.enum(['answered', 'skipped', 'declined']).optional(),
  via: z.enum(['voice', 'typed']).optional(),
  /** The words may have been misheard: the brain reads them back before it believes or keeps them. */
  unclear: z.boolean().optional(),
}).strict();

export const NextTurnBody = z.object({
  /** One per answer; a repeat with the same id never keeps the answer twice. */
  turnId: Id,
  turns: z.array(Turn).max(MAX_TURNS)
    .refine((turns) => turns.reduce((sum, t) => sum + t.text.length, 0) <= MAX_CONVERSATION_UNITS),
  /** The sources connected now, by their ids. */
  connected: z.array(z.string().regex(/^[a-z0-9][a-z0-9_-]{0,39}$/)).max(20),
}).strict();
export type NextTurnBody = z.infer<typeof NextTurnBody>;

const Basis = z.object({ kind: z.string().min(1).max(40), quote: z.string().min(1).max(300) });

export const NextTurnResponse = z.object({
  turnId: z.string(),
  questionId: z.string().min(1).max(MAX_ID_UNITS),
  move: z.enum(['ask', 'offer_connect', 'check', 'done']),
  say: z.string().trim().min(1).max(MAX_SAY_UNITS),
  /** Why it is being asked: where it comes from, and the person's own words or item, quoted. Can be empty. */
  basis: z.array(Basis.strict()),
  stage: z.enum(['baseline', 'specific', 'deeper']),
}).strict();
export type NextTurnResponse = z.infer<typeof NextTurnResponse>;

/** The brain's answer before its reasons are checked one by one; anything else it sends is left behind. */
const AgentNextTurn = NextTurnResponse.omit({ turnId: true, basis: true }).strip().extend({ basis: z.array(z.unknown()).catch([]) });

/**
 * Pure: the brain's answer as the contract says it, or null when it can't be said. A reason that doesn't read
 * is dropped and counted, never the question with it. `turnId` is always the one that was asked about.
 */
export function mapNextTurn(raw: unknown, turnId: string): { body: NextTurnResponse; dropped: number } | null {
  const parsed = AgentNextTurn.safeParse(raw);
  if (!parsed.success) return null;
  const { questionId, move, say, stage } = parsed.data;
  const basis = parsed.data.basis.flatMap((b) => {
    const read = Basis.safeParse(b);
    return read.success ? [read.data] : [];
  });
  return { body: { turnId, questionId, move, say, basis, stage }, dropped: parsed.data.basis.length - basis.length };
}
