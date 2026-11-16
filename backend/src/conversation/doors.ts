import { createHash } from 'node:crypto';
import type { Router } from 'express';
import { z } from 'zod';
import type { DoorFactory } from '../doors/door.js';
import { AgentCallError, DoorError, SPEND_RETRY_FALLBACK_SECONDS } from '../doors/errors.js';
import type { ConversationReply, ConversationStore } from './store.js';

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
 *   same key, pending, older     look for the owner's exact client-key marker: complete -> exact reply
 *                                pointer (or confirmed silence), no brain call; pending -> retry with its
 *                                stored entry link, never finalize silence. Unmarked turns, and a brain
 *                                whose schema has no marker columns yet, use the text/time fallback;
 *                                nothing landed -> call the brain once more.
 *   what ends a pending marker   its entry link is gone (the entry was deleted): not_found. Still pending
 *                                (or unreadable) after 30 min of retries: not_found. Neither calls the
 *                                brain, and the row is kept so a stray retry cannot ask without the link;
 *                                the 48 h prune removes it.
 *   brain refused before writing (400, 429 spend, no connection and nothing landed)
 *                                the pending row is deleted so the retry calls again
 * `cut` (the sentences the guard removed) is never read past the brain's answer.
 */
export interface ConversationDoorDeps {
  store: ConversationStore;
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

const SOURCE_KINDS = ['entry', 'fact', 'answer', 'pattern', 'saved', 'turn'] as const;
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

/** Longer than the brain call's 60 s: a pending row younger than this may still be in flight. */
export const IN_FLIGHT_SECONDS = 75;
const BRAIN_TIMEOUT_MS = 60_000;
/**
 * How long a send that the brain holds as a pending marker is retried. Past it the door answers
 * `not_found` (final for the outbox) instead of asking the brain again on every retry: a refusal that
 * repeats (the linked entry is gone and no tombstone says so) would otherwise loop until the 48 h prune.
 */
export const PENDING_GIVE_UP_SECONDS = 30 * 60;
/** The brain stamps its turns with its own clock; this much slack keeps a skewed clock from hiding the person's words. */
const CLOCK_SLACK_MS = 2_000;

const sourceKindOf = (kind: unknown): SourceKind | null => {
  if (kind === 'item') return 'entry';
  if (kind === 'said_today') return 'turn';
  return (SOURCE_KINDS as readonly unknown[]).includes(kind) ? (kind as SourceKind) : null;
};

/** The brain's `used` through contract 02 §1's SourceRef rules: its kinds renamed, unknown kinds dropped, never passed raw. */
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
  const { store } = deps;
  router.post('/conversation', door({
    name: 'conversation.send',
    bucket: 'expensive',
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
        const gaveUp = began.ageSeconds >= PENDING_GIVE_UP_SECONDS;
        const found = await store.findLanded({ ...base, text: body.text, sinceIso: since }).catch((err: unknown) => {
          // A marker that cannot be read (its entry or reply is unavailable) will not read better later.
          if (gaveUp) throw new DoorError('not_found');
          throw err;
        });
        if (found.landed && found.state === 'complete') {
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
          if (!found.rawContentId || gaveUp) throw new DoorError('not_found');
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
        } else if (f?.kind === 'network') {
          // No answer at all: if the connection never opened nothing landed; check before letting the retry call again.
          // A lookup that fails proves nothing: keep the row pending and let the network error through.
          const landed = await store.findLanded({ ...base, text: body.text, sinceIso: new Date(ctx.now - CLOCK_SLACK_MS).toISOString() })
            .catch(() => ({ landed: true }) as const);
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
