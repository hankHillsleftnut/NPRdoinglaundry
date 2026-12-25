import type { Router } from 'express';
import { z } from 'zod';
import type { DoorFactory } from '../doors/door.js';
import { DoorError } from '../doors/errors.js';
import { ACCESS_STATES } from '../access/store.js';
import { CLOCK_SKEW_MS } from '../entries/doors.js';
import { ACCEPTED_QUESTION_KEYS, AnswerCreateBody, GIVEN, MAX_ANSWER_AGE_MS, composeProfile, profileKey } from './profile.js';
import type { OnboardingStore, StoredAnswer } from './store.js';
import { MIN_VOICE_MS, REFLECT_WITH_VOICE_MS, ReflectBody, reflect, type ReflectModel } from './reflect.js';
import { mapDreaming, type AgentDreaming } from './dreaming.js';
import { NEXT_TURN_TIMEOUT_MS, NextTurnBody, mapNextTurn, nextTurnAllowed } from './next-turn.js';

/**
 * First run's doors (BE2.2b.min, contract 01 §3 and §4):
 *   POST /v2/onboarding/answers   one answer, once (Idempotency-Key = clientEntryId)
 *   POST /v2/onboarding/complete  approved -> member, idempotent
 *   POST /v2/onboarding/reflect   a short line said back after a spoken answer (WK.onboarding-voice, F340):
 *                                 one small model call, checked by rules, a neutral line otherwise;
 *                                 nothing stored, nothing about the words logged (reflect.ts)
 *   GET  /v2/onboarding/dreaming  the getting-ready page's thinking-aloud lines from the brain's first
 *                                 read of calendar and mail (change 48, dreaming.ts); never logged
 *   POST /v2/onboarding/next-turn the next thing Retro says in the conversation, chosen by the brain; off
 *                                 unless its switch names the person; nothing stored or logged (next-turn.ts)
 * Answers and complete never call the brain while answering. A new answer re-composes the
 * person's profile (their latest answer per key, as question line + answer)
 * into one `onboarding_profile` row, so the newest row is current whenever
 * complete arrives. Nothing is handed to ingest per answer: the brain makes
 * nothing until the person is a member anyway (brain #144), so one ingest
 * per person is started by `complete`, of the newest profile row, by the
 * one call that moved them approved -> member (BE.ingest-on-complete). The
 * answer row itself is never ingested (store.ts). Nothing here is open to
 * waitlisted people. The log line carries the door, the user, the status and
 * the time: never the words, never a question's line.
 */
export interface OnboardingDoorDeps {
  onboarding: OnboardingStore;
  /** Starts the brain's read of one stored row (the newest profile, from complete), after the response; never throws into the door. */
  startIngest: (userId: string, rawContentId: string) => void;
  /** Writes the reflection (F340). Absent or null: every answer gets a neutral line, never a spliced one. */
  reflectModel?: ReflectModel | null;
  /**
   * F371: voices the reflection in the same answer when the app asks (`voice: true`), so a turn is one round trip.
   * Answers the audio and what it cost, or null audio when it could not be voiced; never throws. Absent: no audio.
   */
  speakLine?: (line: string, budgetMs: number) => Promise<{ audio: Buffer | null; usd: number }>;
  /** The clock for the shared budget; real time unless a test passes its own. */
  nowMs?: () => number;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Contract 01 §1's Answer (fixture 01/answer.create.response.json). */
export const Answer = z.object({
  id: z.string().regex(UUID),
  questionKey: z.enum([...ACCEPTED_QUESTION_KEYS, 'unknown'] as const),
  text: z.string(),
  given: z.enum([...GIVEN, 'unknown'] as const),
  createdAt: z.string().datetime(),
}).strict();
export type Answer = z.infer<typeof Answer>;
export const AnswerResponse = z.object({ answer: Answer }).strict();
/** Fixture 01/onboarding.complete.response.json. */
export const CompleteResponse = z.object({ access: z.object({ state: z.enum(ACCESS_STATES) }).strict() }).strict();
export type CompleteResponse = z.infer<typeof CompleteResponse>;

const Empty = z.object({}).strict();

export function toAnswer(a: StoredAnswer): Answer {
  return { id: a.id, questionKey: a.questionKey, text: a.text, given: a.given, createdAt: a.createdAt };
}

export function mountOnboardingDoors(router: Router, door: DoorFactory, deps: OnboardingDoorDeps): void {
  /**
   * Composes the caller's profile from their latest answers, the onboarding chat's included, and stores it once
   * per composition (the key is the answer ids + text, so the same profile is
   * the same row). Null when there is no profile text (every answer skipped);
   * then any profile still pending from earlier words is retired (marked
   * completed), so the brain is not left waiting on words the person took back.
   */
  async function storeProfile(userId: string, now: number): Promise<{ id: string; created: boolean } | null> {
    const profile = composeProfile(...await Promise.all([deps.onboarding.latestAnswers(userId), deps.onboarding.chatAnswers(userId)]));
    if (profile.text === '') {
      await deps.onboarding.retireProfiles(userId, new Date(now).toISOString());
      return null;
    }
    return deps.onboarding.saveProfile({
      userId, text: profile.text, key: profileKey(profile.seenIds, profile.text), answers: profile.answerIds.length,
      createdAtIso: profile.newestArrival ?? new Date(now).toISOString(), nowIso: new Date(now).toISOString(),
    });
  }

  // One answer. Once per clientEntryId: the header must be the body's id
  // (lower-cased both sides), the fingerprint is key + given + text (never
  // createdAt), a replay answers with the stored row. Then the profile is
  // composed from the caller's rows only and stored once per composition; a
  // replay composes too, so an answer whose profile write failed last time
  // gets it now (and an unchanged profile is never stored twice). No ingest
  // here: complete starts the one ingest.
  router.post('/onboarding/answers', door({
    name: 'onboarding.answers.create',
    bucket: 'write',
    request: AnswerCreateBody,
    call: async (ctx, body) => {
      const key = ctx.idempotencyKey?.toLowerCase();
      const clientEntryId = body.clientEntryId.toLowerCase();
      if (key !== clientEntryId) throw new DoorError('invalid_request');
      const sent = Date.parse(body.createdAt);
      if (sent < ctx.now - MAX_ANSWER_AGE_MS) throw new DoorError('invalid_request');
      // The person's moment, unless their clock is ahead: then it is now, and counted.
      const skewed = sent > ctx.now + CLOCK_SKEW_MS;
      const saved = await deps.onboarding.saveAnswer({
        userId: ctx.userId, clientEntryId, questionKey: body.questionKey, given: body.given, text: body.text,
        createdAtIso: new Date(skewed ? ctx.now : sent).toISOString(), appVersion: ctx.appVersion,
      });
      if (saved.outcome === 'mismatch') throw new DoorError('idempotency_mismatch');

      await storeProfile(ctx.userId, ctx.now);
      return { created: saved.outcome === 'created', answer: saved.answer, skewed };
    },
    map: (r) => ({ answer: toAnswer(r.answer) }),
    status: (r) => (r.created ? 201 : 200),
    // Counted once, when the answer is stored; a replay of a clamped answer is not a second skew.
    logCounts: (r) => (r.skewed && r.created ? { clockSkew: 1 } : {}),
  }));

  // The line Retro says back after a spoken answer, before the next question (F340). One small model call
  // (the `voice` bucket, 30 a minute, with the daily spend cap: F365, the app asks ahead of the answer being
  // accepted, up to three times a question, so it shares the voice's room and not the expensive doors' ten), its line checked by reflect.ts's rules;
  // a slow, failed or refused line is a neutral one. The log line carries the cost and counts, never a word:
  // `events` 1 when the line was written for this answer, `failures` 1 when a model call failed or was refused.
  router.post('/onboarding/reflect', door({
    name: 'onboarding.reflect',
    bucket: 'voice',
    request: ReflectBody,
    call: async (_ctx, body) => {
      const clock = deps.nowMs ?? Date.now;
      const started = clock();
      const written = await reflect(body, { model: deps.reflectModel ?? null });
      if (body.voice !== true) return written;
      // The voice gets what the model left of the shared budget; too little, and the text goes back alone, now.
      const left = REFLECT_WITH_VOICE_MS - (clock() - started);
      const spoken = deps.speakLine && left >= MIN_VOICE_MS ? await deps.speakLine(written.body.reflection, left) : { audio: null, usd: 0 };
      return { ...written, body: { ...written.body, audio: spoken.audio ? spoken.audio.toString('base64') : null }, usd: written.usd + spoken.usd };
    },
    map: (r) => r.body,
    cost: (r) => r.usd,
    logCounts: (r) => ({ events: r.fellBack === 'none' ? 1 : 0, ...(r.fellBack === 'failed' || r.fellBack === 'refused' ? { failures: 1 } : {}) }),
  }));

  // The getting-ready page's thinking-aloud lines (change 48, F260), polled every 10 s while the page is
  // up. The brain answers from memory; this door re-checks each line's shape and drops (and counts) any
  // line that fails. The log line carries counts only (events = lines shown), never a line.
  router.get('/onboarding/dreaming', door({
    name: 'onboarding.dreaming',
    bucket: 'read',
    request: Empty,
    call: async (ctx) => mapDreaming(await ctx.agent.get<AgentDreaming>(`/onboarding/dreaming/${ctx.userId}`, { timeoutMs: 5_000, retry: 'read' })),
    map: (r) => r.body,
    logCounts: (r) => ({ events: r.body.lines.length, ...(r.dropped ? { dropped: r.dropped } : {}) }),
  }));

  // The next thing to say (next-turn.ts). In the `voice` bucket with the reflection and the spoken lines, one of
  // each a turn, and under its daily spend cap. The brain checks and records its own model spend, so no cost is
  // reported here. Never retried: a second try would pay for a second question, and the app has its own to ask.
  // The log line's `events` is 1 once the conversation is past the easy questions (any stage but
  // `baseline`); no word is logged.
  router.post('/onboarding/next-turn', door({
    name: 'onboarding.next_turn',
    bucket: 'voice',
    request: NextTurnBody,
    call: async (ctx, body) => {
      if (!nextTurnAllowed(ctx.userId)) throw new DoorError('not_found');
      const said = mapNextTurn(await ctx.agent.post<unknown>('/onboarding/next-turn', { userId: ctx.userId, ...body }, { timeoutMs: NEXT_TURN_TIMEOUT_MS, retry: 'none' }), body.turnId);
      if (!said) throw new DoorError('upstream_unavailable');
      return said;
    },
    map: (r) => r.body,
    logCounts: (r) => ({ events: r.body.stage === 'baseline' ? 0 : 1, ...(r.dropped ? { dropped: r.dropped } : {}) }),
  }));

  // The end of first run. The profile is composed and stored first (idempotent:
  // an unchanged profile is the row already stored), then one guarded UPDATE
  // (only `approved` moves), so a retry, or two at once, answer the same;
  // member and staff stay as they are. A waitlisted person never gets here
  // (the gate answers invite_required). Profile before flip: if the store
  // fails, the person is still approved and the retry does both again; the
  // other order would flip first, fail, and leave a member whose retry sees
  // nothing to move and never hands the profile over. The one call that moved
  // the person hands their newest profile row to ingest. A retry, a second
  // call, or a member or staff caller starts none; so does a person with no
  // profile text (every answer skipped).
  router.post('/onboarding/complete', door({
    name: 'onboarding.complete',
    bucket: 'write',
    request: Empty,
    call: async (ctx) => {
      const stored = await storeProfile(ctx.userId, ctx.now);
      const done = await deps.onboarding.complete(ctx.userId);
      if (done === null) throw new DoorError('unauthenticated');
      // The database moved under the gate (a staff pause or a reset): its answer wins.
      if (done.state === 'waitlisted') throw new DoorError('invite_required');
      if (done.state === 'suspended') throw new DoorError('suspended');
      if (done.moved && stored) deps.startIngest(ctx.userId, stored.id);
      return done.state;
    },
    map: (state): CompleteResponse => ({ access: { state } }),
  }));
}
