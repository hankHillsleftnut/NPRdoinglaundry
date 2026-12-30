import type { Router } from 'express';
import { z } from 'zod';
import type { DoorContext, DoorFactory } from '../doors/door.js';
import { DoorError } from '../doors/errors.js';
import type { ClaimRef, CorrectionStore } from './store.js';
import { forgetPortrait } from '../you/portrait-cache.js';

/**
 * "Not right" (BE1.7; contract 02 §6):
 *   POST /v2/corrections          { text, about? }            what the person said, in their words
 *   POST /v2/corrections/confirm  { kind, id, mode, note? }   the claim they picked, and whether it was wrong or has changed
 *
 * Without `about`, the first door is the brain's `/corrections`: a model
 * proposes which claim the words are about, and the brain applies only an
 * unambiguous one. With `about` (the person tapped "not right" on one item),
 * the door never lets the model apply a correction to a claim other than the
 * one they tapped, and never picks `wrong` vs `changed` for them: it checks
 * the claim is theirs and live, calls no model, and answers `confirm` with
 * that one claim; the app's one tap sends confirm with their words as `note`.
 *
 * Confirm checks ownership in the shared tables first (another person's claim
 * is `not_found` before the brain is called). When what the person asks for
 * already holds (`changed` on a claim no longer live; `wrong` on one they
 * already rejected) it answers `applied` with `retired: 0` without calling the
 * brain: a retry after a lost response is a success, never a 404 and never a
 * second application. A `wrong` on a claim that is merely retired (an earlier
 * `changed`, superseded, contradicted, its support gone) still reaches the
 * brain once, because only its apply_correction records the rejection that
 * stops the claim coming back; the door never pretends to have done that. The
 * door adds `target` and `echo`, which the brain's confirm route omits.
 *
 * Once the brain has applied a correction, the caller's cached portrait
 * (`GET /v2/you/portrait`, kept for an hour) would still show the retired
 * claim: both doors drop it (`forgetPortrait`, BE5.know; contract 05 §4), for
 * the token's user only, never for the claim's owner by id.
 */
export interface CorrectionDoorDeps {
  store: CorrectionStore;
}

const KINDS = ['fact', 'answer', 'pattern'] as const;
const ClaimRefIn = z.object({ kind: z.enum(KINDS), id: z.string().uuid() }).strict();

/** The body of POST /v2/corrections: the words, trimmed, 1-2,000; the tapped claim when there is one. */
export const CorrectionBody = z.object({
  text: z.string().trim().min(1).max(2000),
  about: ClaimRefIn.optional(),
}).strict();
export type CorrectionBody = z.infer<typeof CorrectionBody>;

/** The body of POST /v2/corrections/confirm: which claim, wrong or changed, and the person's words if any. */
export const ConfirmBody = z.object({
  kind: z.enum(KINDS),
  id: z.string().uuid(),
  mode: z.enum(['wrong', 'changed']),
  // Trimmed; an empty note is no note, so nothing is stored as the rejection's note.
  note: z.string().trim().max(2000).optional().transform((s) => (s ? s : undefined)),
}).strict();
export type ConfirmBody = z.infer<typeof ConfirmBody>;

const Target = z.object({ kind: z.enum(KINDS), id: z.string().uuid(), text: z.string() }).strict();

/** What POST /v2/corrections answers (contract 02 §6; fixtures correction.applied/confirm/ask/not.json). */
export const CorrectionOut = z.discriminatedUnion('outcome', [
  z.object({ outcome: z.literal('notACorrection') }).strict(),
  z.object({ outcome: z.literal('applied'), target: Target, retired: z.number().int().min(0), echo: z.string() }).strict(),
  z.object({ outcome: z.literal('confirm'), candidates: z.array(Target).max(3) }).strict(),
  z.object({ outcome: z.literal('askOwnWords'), target: Target, quote: z.string(), writtenOn: z.string().nullable() }).strict(),
]);
export type CorrectionOut = z.infer<typeof CorrectionOut>;

/** What POST /v2/corrections/confirm answers (fixture correction.confirm.response.json). */
export const ConfirmOut = z.object({
  outcome: z.literal('applied'),
  retired: z.number().int().min(0),
  target: Target,
  echo: z.string(),
}).strict();
export type ConfirmOut = z.infer<typeof ConfirmOut>;

/** How many candidates the app shows for one tap (contract 02 §6: most likely first). */
const MAX_CANDIDATES = 3;

/**
 * The echo the door builds (the brain's target.ts rule, in Retro's lower-case
 * voice): the claim's text cut at 120, and how many things built on it went
 * with it when more than the claim itself was retired.
 */
export function echoFor(text: string, retired: number): string {
  const built = retired > 1 ? `, and ${retired - 1} thing${retired > 2 ? 's' : ''} built on it` : '';
  // Cut on code points, never inside a surrogate pair: a lone half is not valid JSON text for the app's decoder.
  return `got it. i'll stop saying "${Array.from(text).slice(0, 120).join('')}"${built}.`;
}

/** The brain's echo ("Got it. I'll stop saying …") in Retro's voice: lower-case, the quoted words untouched. */
function lowerVoice(echo: string): string {
  const voiced = echo.replace(/^Got it\. I'll\b/, "got it. i'll");
  return voiced.charAt(0).toLowerCase() + voiced.slice(1);
}

/** The brain's candidate (src/corrections/target.ts): numbered for its model, the number dropped here. */
interface BrainCandidate { n?: unknown; kind?: unknown; id?: unknown; text?: unknown }
type BrainCorrection =
  | { outcome: 'not_a_correction' }
  | { outcome: 'applied'; target: BrainCandidate; retired: number; echo: string }
  | { outcome: 'confirm'; candidates: BrainCandidate[] }
  | { outcome: 'ask_own_words'; target: BrainCandidate; quote: string; writtenOn: string | null };

type ClaimKind = ClaimRef['kind'];
const isKind = (v: unknown): v is ClaimKind => typeof v === 'string' && (KINDS as readonly string[]).includes(v);

/** A target as the contract names it; null when the brain named a kind the confirm door does not take. */
function toTarget(c: BrainCandidate): z.infer<typeof Target> | null {
  if (!isKind(c.kind) || typeof c.id !== 'string') return null;
  return { kind: c.kind, id: c.id, text: typeof c.text === 'string' ? c.text : '' };
}

/** What the create door's call returns: the brain's answer, or the door's own confirm for a tapped claim. */
type CreateResult = { brain: BrainCorrection; dropped: number };

function mapCorrection(r: CreateResult): CorrectionOut {
  const b = r.brain;
  switch (b.outcome) {
    case 'not_a_correction':
      return { outcome: 'notACorrection' };
    case 'applied': {
      const target = toTarget(b.target);
      if (!target) throw new Error('corrections.create: the brain applied a correction to a kind the contract has no name for');
      if (typeof b.retired !== 'number' || !Number.isInteger(b.retired) || b.retired < 0 || typeof b.echo !== 'string') throw new Error('corrections.create: the brain applied without a count or an echo');
      return { outcome: 'applied', target, retired: b.retired, echo: lowerVoice(b.echo) };
    }
    case 'confirm':
      return { outcome: 'confirm', candidates: b.candidates.map(toTarget).filter((t): t is NonNullable<typeof t> => t !== null).slice(0, MAX_CANDIDATES) };
    case 'ask_own_words': {
      const target = toTarget(b.target);
      if (!target) throw new Error('corrections.create: the brain asked about a kind the contract has no name for');
      return { outcome: 'askOwnWords', target, quote: b.quote, writtenOn: b.writtenOn ?? null };
    }
    default:
      throw new Error('corrections.create: the brain answered with an outcome the contract has no name for');
  }
}

/**
 * The confirm door's work, for the door that also needs it (BE5.node's "not right"):
 * the ownership read (`not_found` for a claim that is not the caller's), the
 * short-circuit when what they ask already holds, the brain's `/corrections/confirm`
 * and the portrait drop. Behaviour is the confirm door's, unchanged.
 */
export async function confirmClaim(
  ctx: DoorContext,
  deps: CorrectionDoorDeps,
  req: { kind: ClaimKind; id: string; mode: 'wrong' | 'changed'; note?: string | undefined },
): Promise<{ retired: number; target: z.infer<typeof Target>; repeated: boolean }> {
  const ref: ClaimRef = { kind: req.kind, id: req.id };
  const claim = await deps.store.claim(ctx.userId, ref);
  if (!claim) throw new DoorError('not_found');
  const target = { ...ref, text: claim.text };
  // What they ask for already holds (a retry, or the other device): nothing to apply, nothing to record.
  // "changed" needs the claim gone; "wrong" needs the rejection recorded too, which only the brain writes.
  const holds = req.mode === 'changed' ? !claim.live : claim.rejected;
  if (holds) return { retired: 0, target, repeated: true };
  const r = await ctx.agent.post<{ outcome?: unknown; retired?: unknown }>(
    '/corrections/confirm',
    { userId: ctx.userId, kind: req.kind, id: req.id, mode: req.mode, ...(req.note !== undefined ? { note: req.note } : {}) },
    { timeoutMs: 15_000, retry: 'none' },
  );
  if (r?.outcome !== 'applied' || typeof r.retired !== 'number' || !Number.isInteger(r.retired) || r.retired < 0) throw new Error('corrections.confirm: the brain answered without a count');
  // Applied (a rejection recorded, claims retired): the caller's cached portrait is stale, so the next read asks the brain again.
  forgetPortrait(ctx.userId);
  return { retired: r.retired, target, repeated: false };
}

export function mountCorrectionDoors(router: Router, door: DoorFactory, deps: CorrectionDoorDeps): void {
  router.post('/corrections', door({
    name: 'corrections.create',
    bucket: 'expensive',
    needsSubscription: true,
    request: CorrectionBody,
    // A tapped claim must be the caller's and still believed; anything else is `not_found` before the brain.
    owns: async (ctx, req) => req.about === undefined || (await deps.store.claim(ctx.userId, req.about))?.live === true,
    call: async (ctx, req) => {
      if (req.about) {
        // The person said which claim: no model picks for them, so no model is called and nothing is spent.
        const claim = await deps.store.claim(ctx.userId, req.about);
        if (!claim?.live) throw new DoorError('not_found');
        return { brain: { outcome: 'confirm', candidates: [{ kind: req.about.kind, id: req.about.id, text: claim.text }] }, dropped: 0 } satisfies CreateResult;
      }
      const brain = await ctx.agent.post<BrainCorrection>('/corrections', { userId: ctx.userId, text: req.text }, { timeoutMs: 30_000, retry: 'none' });
      if (typeof brain?.outcome !== 'string') throw new Error('corrections.create: the brain answered without an outcome');
      // The brain changed what it believes: the next portrait read must ask it again, not serve the hour-old one.
      if (brain.outcome === 'applied') forgetPortrait(ctx.userId);
      const dropped = brain.outcome === 'confirm' ? brain.candidates.filter((c) => toTarget(c) === null).length : 0;
      return { brain, dropped } satisfies CreateResult;
    },
    map: mapCorrection,
    // A candidate of a kind the contract has no name for is left out and counted in the door log (the log's closed field list has no other count for this door).
    logCounts: (r) => (r.dropped ? { dropped: r.dropped } : {}),
  }));

  router.post('/corrections/confirm', door({
    name: 'corrections.confirm',
    bucket: 'write',
    request: ConfirmBody,
    owns: async (ctx, req) => (await deps.store.claim(ctx.userId, { kind: req.kind, id: req.id })) !== null,
    call: (ctx, req) => confirmClaim(ctx, deps, req),
    map: (r): ConfirmOut => ({ outcome: 'applied', retired: r.retired, target: r.target, echo: echoFor(r.target.text, r.retired) }),
  }));
}
