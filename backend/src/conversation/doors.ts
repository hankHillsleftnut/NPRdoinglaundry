import { createHash } from 'node:crypto';
import type { Router } from 'express';
import { z } from 'zod';
import type { DoorFactory } from '../doors/door.js';
import { AgentCallError, DoorError, SPEND_RETRY_FALLBACK_SECONDS } from '../doors/errors.js';
import type { DoorLogLine } from '../utils/log.js';
import { MarkerUnreadableError, type ConversationReply, type ConversationStore } from './store.js';
import { BRAIN_MAX_RUN_SECONDS } from '../threads/store.js';

/**
 * `POST /v2/conversation` (BE.conversation; contract 02 §2): what the person
 * writes reaches Retro once, and the reply comes back whole (buffered: the
 * brain's guard cuts sentences after generation, so a stream would show words
 * it later removes).
 *
 * The brain's POST /conversation is not idempotent, so this door is, by the
 * `clientTurnId` (the Idempotency-Key): migration 031 keeps one row per
 * (person, key) with a hash of the text and the reply.
 *   tombstoned key               not_found, before any replay or new brain call (checked inside
 *                                conversation_send_begin, under the lock the delete holds; 044)
 *   new key                      pending row, call the brain (60 s, no retry), done with the reply
 *   same key, other text         409 idempotency_mismatch, brain not called
 *   same key, done               the stored reply, brain not called
 *   same key, pending < 75 s     upstream_timeout with retryAfterSeconds, brain not called (in flight)
 *   same key, pending, older     (B93) the brain may take 240 s and this door stops waiting at 60 s, so until
 *                                300 s a send whose words landed and whose reply has not is STILL RUNNING:
 *                                upstream_timeout with a short retryAfterSeconds, no second brain call and
 *                                never silence. The reply is handed over on the first retry after it lands.
 *                                Then, and past 300 s:
 *                                look for the owner's exact client-key marker: complete -> exact reply
 *                                pointer (or confirmed silence), no brain call; pending -> retry with its
 *                                stored entry link, never finalize silence. Unmarked turns, and a brain
 *                                whose schema has no marker columns yet, use the text/time fallback;
 *                                nothing landed -> call the brain once more.
 *   what ends a pending marker   its entry link is gone (the entry was deleted): not_found. Refused 3 times
 *                                for a reason a retry cannot change (the brain's 400 on the stored link, or
 *                                a marker that cannot be read): not_found, and later retries are not_found
 *                                with no brain call. The count is of refusals, never of time: a send first
 *                                retried hours later still recovers. The row is kept (not forgotten), so a
 *                                stray retry cannot ask without the link. That holds for 48 h only: the
 *                                prune then makes the key new, and where the link went NULL through a
 *                                brain-side forget there is no tombstone, so a retry after 48 h would
 *                                reach the brain unlinked. not_found is final for the outbox, so no retry
 *                                is expected then.
 *   brain refused before writing (400, 429 spend, no connection and nothing landed)
 *                                the pending row is deleted so the retry calls again
 * `cut` (the sentences the guard removed) is never read past the brain's answer.
 */
export interface ConversationDoorDeps {
  store: ConversationStore;
  /** Where a swallowed recovery-lookup failure is noted: the door name, the person's id and a database code, nothing else. */
  log?: { door(line: DoorLogLine): void };
}

export const ConversationBody = z.object({
  text: z.string().trim().min(1).max(4000),
  clientTurnId: z.string().uuid(),
  // ISO 8601 UTC with a Z; an offset is invalid_request. Not part of the idempotency fingerprint.
  createdAt: z.string().datetime(),
  // The journal entry these words already are (1P review H1): the brain uses that entry instead of saving a
  // second copy, and stamps the turns with it, so deleting the entry removes the words, the reply and what
  // was learned from them. Absent for words that are not an entry. Not part of the fingerprint.
  entryId: z.string().uuid().optional(),
}).strict();
export type ConversationBody = z.infer<typeof ConversationBody>;

export const SOURCE_KINDS = ['entry', 'fact', 'answer', 'pattern', 'saved', 'turn'] as const;
type SourceKind = (typeof SOURCE_KINDS)[number];
const INTENTS = ['fyi', 'question', 'correction', 'chat'] as const;

/** The response schema (fixtures conversation.response*.json): `text: ""` is a valid silent reply. */
export const ConversationOut = z.object({
  reply: z.object({
    text: z.string(),
    intent: z.enum(INTENTS),
    used: z.array(z.object({ kind: z.enum(SOURCE_KINDS), id: z.string().min(1), label: z.string().optional() }).strict()),
  }).strict(),
}).strict();
export type ConversationOut = z.infer<typeof ConversationOut>;

/** Longer than the brain call's 50 s: a pending row younger than this may still be in flight. */
export const IN_FLIGHT_SECONDS = 75;
/**
 * How long this door holds the app's request open for the brain (B93). The brain allows itself 240 s
 * (BRAIN_REPLY_DEADLINE_SECONDS) and keeps writing after this door stops listening, so the two numbers are
 * different on purpose: the app gets `upstream_timeout` after 50 s instead of hanging for four minutes, asks
 * again with the same key, and gets the reply from the database once it has landed (no second brain call).
 * What makes that safe is BRAIN_MAX_RUN_SECONDS (300 s, above the brain's 240 s): until then a send with
 * no reply is "still running", never "silent" and never asked twice.
 * 50 s and not 60 (B4): the app's own request timeout is 60 s and this door does database work before the
 * call, so at 60 s the app always gave up first and never saw the `upstream_timeout` at all.
 */
const BRAIN_TIMEOUT_MS = 50_000;
/** While a reply is still being written the app is told to look again this soon, not at the far end of the brain's limit. */
export const REPLY_POLL_SECONDS = 20;
/** The retry hint for a reply that may still be running `leftSeconds` longer. */
export const pollAfterSeconds = (leftSeconds: number): number => Math.max(1, Math.min(REPLY_POLL_SECONDS, Math.ceil(leftSeconds)));
/**
 * How many refusals end a send the brain holds as a pending marker. A refusal is an answer a retry cannot
 * change: the brain's 400 on the stored entry link (the entry is gone and no tombstone says so), or a
 * marker that cannot be read. Counted on the row (044), not by the clock: time passing is not a refusal.
 */
export const PENDING_REFUSALS_MAX = 3;
/** The door name on the log line for a recovery lookup whose failure was swallowed. */
export const LOOKUP_FAILED_LOG = 'conversation.send.lookup';

/** The database code inside a store error (`... failed (42501)`); never its text. */
const dbCodeOf = (err: unknown): string | undefined => (err instanceof Error ? /failed \(([A-Z0-9]{5,8})\)$/.exec(err.message)?.[1] : undefined);
/** The brain stamps its turns with its own clock; this much slack keeps a skewed clock from hiding the person's words. */
const CLOCK_SLACK_MS = 2_000;

/** The brain's citation kind as the app's (contract fixture docs/team/contracts/fixtures/02/citation-kinds.json); null when it has none. */
export const sourceKindOf = (kind: unknown): SourceKind | null => {
  if (kind === 'item' || kind === 'raw_content') return 'entry';
  if (kind === 'said_today') return 'turn';
  return (SOURCE_KINDS as readonly unknown[]).includes(kind) ? (kind as SourceKind) : null;
};

/**
 * The brain's `used` for STORING a reply (review 5 M6): its kinds renamed, or null when any
 * citation can't be mapped (an unknown kind, no id) or `used` isn't a list. A reply that can't
 * say exactly what it rests on is stored silent: dropping the citation and keeping the text would
 * keep words no forget can ever find (the f217/f226/f234/f241 class).
 */
export function storableUsed(raw: unknown): ConversationReply['used'] | null {
  if (!Array.isArray(raw)) return null;
  for (const u of raw) {
    const ref = (u && typeof u === 'object' ? u : {}) as { kind?: unknown; id?: unknown };
    if (!sourceKindOf(ref.kind) || typeof ref.id !== 'string' || ref.id.length === 0) return null;
  }
  return mapUsed(raw);
}

/** A reply as it may be stored: unchanged, or silent when its `used` can't be stored exactly. */
export function storableReply<T extends { text: string }>(reply: Omit<T, 'used'> & { used: unknown }): T {
  const used = storableUsed(reply.used);
  return (used ? { ...reply, used } : { ...reply, text: '', used: [] }) as unknown as T;
}

/** The brain's `used` through contract 02 §1's SourceRef rules, for SHOWING a stored reply: its kinds renamed, unknown kinds dropped, never passed raw. */
export function mapUsed(raw: unknown): ConversationReply['used'] {
  if (!Array.isArray(raw)) return [];
  const seen = new Set<string>();
  const out: ConversationReply['used'] = [];
  for (const u of raw) {
    const ref = (u && typeof u === 'object' ? u : {}) as { kind?: unknown; id?: unknown };
    const kind = sourceKindOf(ref.kind);
    if (!kind || typeof ref.id !== 'string' || ref.id.length === 0) continue;
    const key = `${kind}:${ref.id}`;
    if (seen.has(key)) continue;
    seen.add(key);
    out.push({ kind, id: ref.id });
  }
  return out;
}

interface BrainReply { intent?: unknown; reply?: unknown; used?: unknown }

/** The brain's answer as the app gets it. `cut` and the cost are never read. */
function toReply(brain: BrainReply): ConversationReply {
  const intent = (INTENTS as readonly unknown[]).includes(brain?.intent) ? (brain.intent as ConversationReply['intent']) : 'chat';
  return { text: typeof brain?.reply === 'string' ? brain.reply : '', intent, used: mapUsed(brain?.used) };
}

const hashOf = (text: string) => createHash('sha256').update(text, 'utf8').digest('hex');

export function mountConversationDoors(router: Router, door: DoorFactory, deps: ConversationDoorDeps): void {
  const { store, log } = deps;
  router.post('/conversation', door({
    name: 'conversation.send',
    bucket: 'expensive',
    needsSubscription: true,
    request: ConversationBody,
    call: async (ctx, body): Promise<ConversationReply> => {
      const clientTurnId = body.clientTurnId.toLowerCase();
      if (ctx.idempotencyKey?.toLowerCase() !== clientTurnId) throw new DoorError('invalid_request');
      const base = { userId: ctx.userId, clientTurnId };
      const nowIso = new Date(ctx.now).toISOString();

      const began = await store.begin({ ...base, textHash: hashOf(body.text), nowIso });
      if (began.outcome === 'no_user') throw new DoorError('unauthenticated');
      if (began.outcome === 'deleted') throw new DoorError('not_found');
      if (began.outcome === 'mismatch') throw new DoorError('idempotency_mismatch');
      if (began.outcome === 'done') return began.reply;
      let rawContentId = body.entryId?.toLowerCase();
      let pendingMarker = false;
      if (began.outcome === 'pending') {
        if (began.ageSeconds < IN_FLIGHT_SECONDS) {
          throw new DoorError('upstream_timeout', { retryAfterSeconds: Math.max(1, Math.ceil(IN_FLIGHT_SECONDS - began.ageSeconds)) });
        }
        // Lost or timed out: did the words land? Look in the shared database before any second call.
        const since = new Date(Date.parse(began.startedAtIso) - CLOCK_SLACK_MS).toISOString();
        const refusedOut = began.refusals >= PENDING_REFUSALS_MAX;
        const found = await store.findLanded({ ...base, text: body.text, sinceIso: since }).catch(async (err: unknown) => {
          // Only a marker that cannot be read counts as a refusal; a database error is thrown as it is and stays retryable.
          if (!(err instanceof MarkerUnreadableError)) throw err;
          if (refusedOut || await store.refuse(base) >= PENDING_REFUSALS_MAX) throw new DoorError('not_found');
          throw err;
        });
        // B93: the brain may still be writing (its limit is 240 s; this door stopped listening at 60 s).
        const stillRunning = began.ageSeconds < BRAIN_MAX_RUN_SECONDS;
        const lookAgain = () => new DoorError('upstream_timeout', { retryAfterSeconds: pollAfterSeconds(BRAIN_MAX_RUN_SECONDS - began.ageSeconds) });
        if (found.landed && found.state === 'complete') {
          // Words with no reply after them are silence only when the brain's own marker says so, or when it can no longer be writing.
          if (!found.companion && !found.exact && stillRunning) throw lookAgain();
          const reply: ConversationReply = found.companion
            ? { text: found.companion.text, intent: 'chat', used: mapUsed(found.companion.used) }
            : { text: '', intent: 'fyi', used: [] };
          await store.finish({ ...base, reply, nowIso });
          return reply;
        }
        if (found.landed && found.state === 'pending') {
          // The person committed but the reply did not. The stored link owns the retry, whatever the body says.
          // The link only goes NULL when the entry's row is deleted: there is nothing left to reply to. The
          // row stays (not forgotten), so a later retry of this key cannot reach the brain without the link.
          // Refused out: the brain is not asked again, however old or young the send is.
          if (!found.rawContentId || refusedOut) throw new DoorError('not_found');
          rawContentId = found.rawContentId;
          pendingMarker = true;
        }
      }

      // Ours to send: the brain is called once, with the token's person only.
      let brain: BrainReply;
      try {
        brain = await ctx.agent.post<BrainReply>('/conversation', {
          userId: ctx.userId, text: body.text, ...(rawContentId ? { rawContentId, clientTurnId } : {}),
        }, { timeoutMs: BRAIN_TIMEOUT_MS, retry: 'none' });
      } catch (err) {
        const f = err instanceof AgentCallError ? err.failure : null;
        if (f?.kind === 'http' && f.status === 429) {
          // This call wrote nothing, but a recovered pending marker already owns words and an entry link.
          if (!pendingMarker) await store.forgetAttempt(base);
          throw new DoorError('spend_limited', { retryAfterSeconds: SPEND_RETRY_FALLBACK_SECONDS });
        }
        if (f?.kind === 'http' && f.status === 400) {
          if (!pendingMarker) await store.forgetAttempt(base);
          // A recovered marker keeps its row; a refusal that repeats ends it instead of asking for ever.
          else if (await store.refuse(base) >= PENDING_REFUSALS_MAX) throw new DoorError('not_found');
        } else if (f?.kind === 'network') {
          // No answer at all: if the connection never opened nothing landed; check before letting the retry call again.
          // A lookup that fails proves nothing: keep the row pending and let the network error through.
          const landed = await store.findLanded({ ...base, text: body.text, sinceIso: new Date(ctx.now - CLOCK_SLACK_MS).toISOString() })
            .catch((lookupErr: unknown) => {
              const dbCode = dbCodeOf(lookupErr);
              log?.door({ door: LOOKUP_FAILED_LOG, userId: ctx.userId, status: 500, code: 'internal', ms: 0, ...(dbCode ? { dbCode } : {}) });
              return { landed: true } as const;
            });
          if (!landed.landed) await store.forgetAttempt(base);
        }
        // Timeouts and 5xx stay pending: the brain may have written, so the retry resolves from the database first.
        throw err;
      }
      const reply = toReply(brain);
      await store.finish({ ...base, reply, nowIso: new Date(ctx.now).toISOString() });
      return reply;
    },
    map: (reply): ConversationOut => ({ reply }),
  }));
}
