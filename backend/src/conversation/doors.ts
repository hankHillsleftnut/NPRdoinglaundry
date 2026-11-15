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
 *   new key                      pending row, call the brain (60 s, no retry), done with the reply
 *   same key, other text         409 idempotency_mismatch, brain not called
 *   same key, done               the stored reply, brain not called
 *   same key, pending < 75 s     upstream_timeout with retryAfterSeconds, brain not called (in flight)
 *   same key, pending, older     look in the shared `conversation_turns` for the person's words
 *                                since the attempt began: found -> they landed, answer the reply
 *                                that follows (or silence) and mark done, no brain call; not found ->
 *                                call the brain once more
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

/** Longer than the brain call's 60 s: a pending row younger than this may still be in flight. */
export const IN_FLIGHT_SECONDS = 75;
const BRAIN_TIMEOUT_MS = 60_000;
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
      if (began.outcome === 'mismatch') throw new DoorError('idempotency_mismatch');
      if (began.outcome === 'done') return began.reply;
      if (began.outcome === 'pending') {
        if (began.ageSeconds < IN_FLIGHT_SECONDS) {
          throw new DoorError('upstream_timeout', { retryAfterSeconds: Math.max(1, Math.ceil(IN_FLIGHT_SECONDS - began.ageSeconds)) });
        }
        // Lost or timed out: did the words land? Look in the shared database before any second call.
        const since = new Date(Date.parse(began.startedAtIso) - CLOCK_SLACK_MS).toISOString();
        const found = await store.findLanded({ userId: ctx.userId, text: body.text, sinceIso: since });
        if (found.landed) {
          const reply: ConversationReply = found.companion
            ? { text: found.companion.text, intent: 'chat', used: mapUsed(found.companion.used) }
            : { text: '', intent: 'fyi', used: [] };
          await store.finish({ ...base, reply, nowIso });
          return reply;
        }
      }

      // Ours to send: the brain is called once, with the token's person only.
      let brain: BrainReply;
      try {
        brain = await ctx.agent.post<BrainReply>('/conversation', {
          userId: ctx.userId, text: body.text, ...(body.entryId ? { rawContentId: body.entryId.toLowerCase() } : {}),
        }, { timeoutMs: BRAIN_TIMEOUT_MS, retry: 'none' });
      } catch (err) {
        const f = err instanceof AgentCallError ? err.failure : null;
        if (f?.kind === 'http' && f.status === 429) {
          // The brain's spend cap answers before it writes anything.
          await store.forgetAttempt(base);
          throw new DoorError('spend_limited', { retryAfterSeconds: SPEND_RETRY_FALLBACK_SECONDS });
        }
        if (f?.kind === 'http' && f.status === 400) {
          await store.forgetAttempt(base);
        } else if (f?.kind === 'network') {
          // No answer at all: if the connection never opened nothing landed; check before letting the retry call again.
          const landed = await store.findLanded({ userId: ctx.userId, text: body.text, sinceIso: new Date(ctx.now - CLOCK_SLACK_MS).toISOString() });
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
