import type { Router } from 'express';
import { z } from 'zod';
import type { DoorFactory, DoorContext } from '../doors/door.js';
import { AgentCallError, DoorError, SPEND_RETRY_FALLBACK_SECONDS } from '../doors/errors.js';
import { mapUsed, pollAfterSeconds, storableReply, IN_FLIGHT_SECONDS } from '../conversation/doors.js';
import { CLOCK_SKEW_MS, MAX_ENTRY_UNITS, SENT_TYPES, decodeCursor, encodeCursor, kindOf, readingOf, LIST_LIMIT } from '../entries/doors.js';
import { requestHash } from '../services/content-insert.js';
import { checkShareUrl } from '../shares/url.js';
import { BREAK_RULES, clockDecision, detectBreak, wordCount, type BreakDecision, type BreakModels, type BreakRules } from './breaks.js';
import type { SpendGate } from './spend.js';
import { MISSING_FUNCTION_CODES } from '../entries/store.js';
import { BRAIN_MAX_RUN_SECONDS, type ReplyIn, type StoredMessage, type StoredThread, type ThreadHead, type ThreadStore } from './store.js';

/**
 * The journal as message threads (changes 6 and 36; F120, F137). Design:
 * pipeline/state/research/threads-14nov.md (option B).
 *
 *   POST /v2/journal/messages                  send into the one endless journal; the server picks the
 *                                              thread: the latest one, or a new one when the message
 *                                              breaks (a long gap, or a clear change of topic)
 *   POST /v2/threads/:id/messages              send into a named thread (the side list's "new thread",
 *                                              or writing in an older thread); never breaks
 *   GET  /v2/threads                           the side list, newest activity first, in keyed pages
 *   GET  /v2/threads/:id                       one thread's messages, in the server's order (position)
 *   POST /v2/threads/:id/messages/:mid/reply   Retro's reply to one message, stored as a message from
 *                                              Retro in journal_messages (never in raw_content, which
 *                                              the brain reads as the person's evidence)
 *
 * Sends are once per clientMessageId (= the Idempotency-Key): 201 stored, 200 replayed (the same
 * message, the same thread, the same position; break detection is not asked twice), 409 the same id
 * with other words, 404 a deleted message or thread. Order is the server's per-thread counter; the
 * phone's time is shown, never sorted on.
 */
export interface ThreadDoorDeps {
  threads: ThreadStore;
  /** Starts the brain's read of one stored row, after the response; never throws into the door. */
  startIngest: (userId: string, rawContentId: string) => void;
  /** The embedding and the small-model check behind topic breaks. Null: topic breaks are off (gap and first only). */
  breakModels: BreakModels | null;
  /** The rule's numbers (the gate is model-specific); BREAK_RULES by default. */
  breakRules?: BreakRules;
  /**
   * The daily spend cap and ledger for the topic check's model calls (review M2). Without it the
   * models are never called, even when given: no journal text reaches a provider outside the cap.
   */
  spend?: SpendGate;
  /** Counts only (never words): a send whose position order differs from its clientSeq order, a break taken. */
  log?: (line: string) => void;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const DAY = /^\d{4}-\d{2}-\d{2}$/;
const noNul = (s: string) => !s.includes('\u0000');
/** The person's message: text for typed and voice (a voice note's transcript); a URL (and an optional note) for a link. */
const MessageFields = z.object({
  clientMessageId: z.string().regex(UUID),
  kind: z.enum(['typed', 'voice', 'link']),
  text: z.string().transform((s) => s.trim()).pipe(z.string().min(1).max(MAX_ENTRY_UNITS)).refine(noNul).optional(),
  url: z.string().trim().max(2048).refine((s) => checkShareUrl(s) !== null).optional(),
  /** ISO 8601, UTC with a Z. The person's moment: shown and used for the gap rule, never for order. */
  createdAt: z.string().datetime().refine((s) => !Number.isNaN(Date.parse(s))),
  /** The phone's own count of its messages in this thread; stored to check order, never sorted on. */
  clientSeq: z.number().int().min(1).max(Number.MAX_SAFE_INTEGER).optional(),
});
const kindFits = (b: { kind: string; text?: string | undefined; url?: string | undefined }) => (b.kind === 'link' ? b.url !== undefined : b.text !== undefined && b.url === undefined);
/** Strict: a client-sent userId or any other field is invalid_request. */
export const MessageBody = MessageFields.strict().refine(kindFits);
export type MessageBody = z.infer<typeof MessageBody>;
const ThreadMessageBody = MessageFields.extend({ id: z.string().regex(UUID) }).strict().refine(kindFits);
const ThreadId = z.object({ id: z.string().regex(UUID) }).strict();
const ReplyParams = z.object({ id: z.string().regex(UUID), mid: z.string().regex(UUID) }).strict();
const limitField = z.preprocess((v) => (typeof v === 'string' && /^\d{1,3}$/.test(v) ? Number(v) : v), z.number().int().min(1).max(LIST_LIMIT.max).optional());
const ListQuery = z.object({ cursor: z.string().min(1).max(200).refine(noNul).optional(), limit: limitField }).strict();
const GetQuery = z.object({
  id: z.string().regex(UUID),
  limit: limitField,
  before: z.preprocess((v) => (typeof v === 'string' && /^\d{1,15}$/.test(v) ? Number(v) : v), z.number().int().min(1).optional()),
}).strict();

const INTENTS = ['fyi', 'question', 'correction', 'chat'] as const;
const SOURCE_KINDS = ['entry', 'fact', 'answer', 'pattern', 'saved', 'turn'] as const;
const REASONS = ['first', 'gap', 'topic', 'manual', 'share', 'legacy'] as const;

/** One message as the app reads it. A person's has kind, reading and replyState; Retro's has replyTo, intent and used. */
export const Message = z.object({
  id: z.string().regex(UUID),
  threadId: z.string().regex(UUID),
  position: z.number().int().min(1),
  role: z.enum(['person', 'retro']),
  kind: z.enum(['typed', 'voice', 'link', 'conversation', 'imported', 'shared']).optional(),
  text: z.string(),
  url: z.string().optional(),
  createdAt: z.string().datetime(),
  day: z.string().regex(DAY),
  reading: z.enum(['waiting', 'reading', 'read', 'failed']).optional(),
  replyState: z.enum(['none', 'pending', 'done', 'silent']).optional(),
  clientSeq: z.number().int().optional(),
  entryId: z.string().regex(UUID).optional(),
  replyTo: z.string().regex(UUID).optional(),
  intent: z.enum(INTENTS).optional(),
  used: z.array(z.object({ kind: z.enum(SOURCE_KINDS), id: z.string().min(1) }).strict()).optional(),
}).strict();
export type Message = z.infer<typeof Message>;

/** How a thread began (change 36): the app draws a quiet divider with a short label for gap and topic. */
export const ThreadBreak = z.object({ reason: z.enum(REASONS), at: z.string().datetime().nullable() }).strict();
export const ThreadSummary = z.object({
  id: z.string().regex(UUID),
  title: z.string().optional(),
  preview: z.string().optional(),
  lastActivityAt: z.string().datetime(),
  messageCount: z.number().int().min(0),
  origin: z.enum(['journal', 'share', 'legacy']),
  legacy: z.boolean(),
  break: ThreadBreak,
}).strict();
export const SendResponse = z.object({
  message: Message,
  thread: z.object({ id: z.string().regex(UUID), startsThread: z.boolean(), break: ThreadBreak }).strict(),
}).strict();
export const ListResponse = z.object({ threads: z.array(ThreadSummary), nextCursor: z.string().nullable() }).strict();
export const GetResponse = z.object({ thread: ThreadSummary, messages: z.array(Message) }).strict();
export const ReplyResponse = z.object({ reply: Message.nullable() }).strict();

const kindOfMessage = (contentType: string | null): Message['kind'] => (contentType === 'link' ? 'link' : contentType ? kindOf(contentType) : undefined);

export function toMessage(m: StoredMessage): Message {
  const base = { id: m.id, threadId: m.threadId, position: m.position, role: m.role, text: m.text, createdAt: m.at, day: m.day };
  if (m.role === 'retro') {
    return { ...base, ...(m.replyTo ? { replyTo: m.replyTo } : {}), intent: m.intent ?? 'chat', used: mapUsed(m.used).map(({ kind, id }) => ({ kind, id })) };
  }
  return {
    ...base,
    ...(kindOfMessage(m.contentType) ? { kind: kindOfMessage(m.contentType) } : {}),
    ...(m.url ? { url: m.url } : {}),
    reading: readingOf(m.processingStatus),
    replyState: m.replyState ?? 'none',
    ...(m.clientSeq !== null ? { clientSeq: m.clientSeq } : {}),
    // the entry behind the message: what `DELETE /v2/entries/:id` takes (the message's own id is the phone's)
    ...(m.entryId ? { entryId: m.entryId } : {}),
  };
}
const toBreak = (h: ThreadHead) => ({ reason: h.breakReason, at: h.brokeAt });
export function toSummary(t: StoredThread): z.infer<typeof ThreadSummary> {
  return {
    id: t.id, ...(t.title ? { title: t.title } : {}), ...(t.preview ? { preview: t.preview } : {}),
    lastActivityAt: t.at, messageCount: t.messages, origin: t.origin, legacy: t.legacy, break: toBreak(t),
  };
}

/** Sent as typed → journal_entry, voice → voice_journal (a transcript), link → link (a placeholder: nothing fetched yet). */
const CONTENT_TYPE_OF = { typed: 'journal_entry', voice: 'voice_journal', link: 'link' } as const;
/**
 * How long this door holds the request open for the brain (why it is not the brain's 240 s is said at
 * POST /v2/conversation, B93). 50 s, under the app's own 60 s request timeout (B4): this door reads the
 * database before it calls the brain, so at 60 s the app always gave up first on a slow reply, saw a
 * network error with no hint, and waited its full 20 s before asking again. Now the app gets
 * `upstream_timeout` while it is still listening.
 */
export const BRAIN_TIMEOUT_MS = 50_000;
const CLOCK_SLACK_MS = 2_000;
/** Turns of a thread the brain is asked to read, newest first (its own budget then trims by characters). */
export const REPLY_CONTEXT_TURNS = 40;

interface Prepared { contentType: string; content: string; extra: Record<string, unknown> | null; atIso: string; skewed: boolean; breakText: string | null }

function prepare(ctx: DoorContext, body: MessageBody): Prepared {
  const contentType = CONTENT_TYPE_OF[body.kind];
  const sent = Date.parse(body.createdAt);
  const skewed = sent > ctx.now + CLOCK_SKEW_MS;
  const atIso = new Date(skewed ? ctx.now : sent).toISOString();
  if (body.kind === 'link') {
    const url = body.url!;
    const note = body.text?.trim();
    // A link is judged by the clock only: a bare address says nothing about the topic.
    return { contentType, content: note ? `${note}\n\n${url}` : url, extra: { url, link_state: 'unread' }, atIso, skewed, breakText: null };
  }
  return { contentType, content: body.text!, extra: null, atIso, skewed, breakText: body.text! };
}

function checkKey(ctx: DoorContext, clientMessageId: string): string {
  const id = clientMessageId.toLowerCase();
  if (ctx.idempotencyKey?.toLowerCase() !== id) throw new DoorError('invalid_request');
  return id;
}

/** Topic breaks off (no models, or a link): the clock rules decide alone, and the record says so. */
const topicOff = (d: BreakDecision | null): BreakDecision =>
  d && d.breaks ? d : { breaks: false, reason: null, detail: { gapSeconds: d?.detail.gapSeconds ?? null, distance: null, judge: null, rule: 'topic_off' } };

/** How many times the journal door chooses a thread for one send; the last one is stored whatever the tail did since. */
const TAIL_TRIES = 3;

interface SendResult { created: boolean; skewed: boolean; message: StoredMessage; thread: ThreadHead; broke: BreakDecision | null; costUsd: number }

/**
 * Before migration 041 is applied every thread function is missing: answer a clean
 * upstream_unavailable (the app shows "try again soon" and keeps its outbox), not internal (review L1).
 */
export function notReadyAware(store: ThreadStore): ThreadStore {
  const notReady = (err: unknown) => {
    const code = /\(([A-Z0-9]+)\)$/.exec(err instanceof Error ? err.message : '')?.[1];
    return code !== undefined && (MISSING_FUNCTION_CODES.has(code) || code === '42P01');
  };
  return Object.fromEntries(Object.entries(store).map(([name, fn]) => [name, async (...args: unknown[]) => {
    try {
      return await (fn as (...a: unknown[]) => Promise<unknown>).apply(store, args);
    } catch (err) {
      if (notReady(err)) throw new DoorError('upstream_unavailable');
      throw err;
    }
  }])) as unknown as ThreadStore;
}

export function mountThreadDoors(router: Router, door: DoorFactory, deps: ThreadDoorDeps): void {
  const threads = notReadyAware(deps.threads);

  async function store(ctx: DoorContext, threadId: string, messageId: string, p: Prepared, body: MessageBody, breakInfo: BreakDecision | null, expectedTail?: { threadId: string | null }) {
    return threads.send({
      userId: ctx.userId, threadId, messageId, contentType: p.contentType, text: p.content, contentDateIso: p.atIso,
      requestHash: requestHash(p.contentType, p.content), appVersion: ctx.appVersion, zone: ctx.timeZone, nowIso: new Date(ctx.now).toISOString(),
      clientSeq: body.clientSeq ?? null, origin: 'journal', extra: p.extra, types: SENT_TYPES,
      breakInfo: breakInfo?.breaks && breakInfo.reason ? { reason: breakInfo.reason, detail: { ...breakInfo.detail } } : null,
      ...(expectedTail ? { expectedTail } : {}),
    });
  }

  function finish(ctx: DoorContext, r: Awaited<ReturnType<ThreadStore['send']>>, p: Prepared, broke: BreakDecision | null): SendResult {
    if (r.outcome === 'deleted' || r.outcome === 'not_found') throw new DoorError('not_found');
    if (r.outcome === 'no_user') throw new DoorError('unauthenticated');
    if (r.outcome === 'mismatch' || !('message' in r)) throw new DoorError('idempotency_mismatch');
    const created = r.outcome === 'created';
    // Numbers only: which rule started a thread (never the words, never an id).
    if (created && broke?.breaks) deps.log?.(`[threads] break ${broke.reason} (${broke.detail.rule})`);
    // A new row is read by the brain once; a replay (or an entry already stored the old way) is not read again.
    if (created && r.message.entryId) deps.startIngest(ctx.userId, r.message.entryId);
    return { created, skewed: p.skewed, message: r.message, thread: r.thread, broke: created ? broke : null, costUsd: broke?.cost?.reduce((n, l) => n + l.usd, 0) ?? 0 };
  }

  const sendMap = (r: SendResult): z.infer<typeof SendResponse> => ({
    message: toMessage(r.message),
    thread: { id: r.thread.id, startsThread: r.message.position === 1, break: toBreak(r.thread) },
  });
  const sendCounts = (r: SendResult) => ({
    ...(r.skewed && r.created ? { clockSkew: 1 } : {}),
  });

  // The endless journal. The thread is the server's choice: the latest, unless this message breaks.
  router.post('/journal/messages', door({
    name: 'journal.send',
    bucket: 'write',
    request: MessageBody,
    call: async (ctx, body): Promise<SendResult> => {
      const messageId = checkKey(ctx, body.clientMessageId);
      const p = prepare(ctx, body);
      // The thread is chosen from a tail read here, then stored under the person's lock (thread_send). If another of
      // their messages landed in between (a second device, two sends in flight), the store answers `tail_moved` and
      // the choice is made again from the new tail. The last try stores without the check, so a send always lands.
      let costUsd = 0;
      const rules = deps.breakRules ?? BREAK_RULES;
      const nowIso = new Date(ctx.now).toISOString();
      // B10: the spend read does not depend on the tail, so it starts with the tail read instead of after it
      // (one round trip less before the send is acknowledged). Only for a message long enough that the topic
      // check can run at all; awaited where it was read before, so a failure surfaces at the same place.
      const spendAllowed = p.breakText !== null && deps.breakModels && deps.spend && wordCount(p.breakText) >= rules.minWords
        ? deps.spend.allowed(ctx.userId, nowIso) : null;
      spendAllowed?.catch(() => undefined);
      for (let attempt = 1; ; attempt++) {
        const t = await threads.tail({ userId: ctx.userId, messageId, context: BREAK_RULES.contextMessages });
        if (t.outcome === 'no_user') throw new DoorError('unauthenticated');
        // A retry lands where the first send did; the detector is not asked again.
        if (t.existing) return finish(ctx, await store(ctx, t.existing.threadId, messageId, p, body, null), p, null);

        const tail = t.tail ? { threadId: t.tail.threadId, lastAtIso: t.tail.lastAtIso, recent: t.tail.recent } : null;
        const clockOnly = () => topicOff(clockDecision(tail, p.atIso, p.breakText ?? '', { ...rules, minWords: Number.MAX_SAFE_INTEGER }));
        let decision: BreakDecision;
        if (p.breakText === null || !deps.breakModels || !deps.spend) {
          decision = clockOnly();
        } else if (clockDecision(tail, p.atIso, p.breakText, rules) === null && !(await (spendAllowed ?? deps.spend.allowed(ctx.userId, nowIso)))) {
          // Over the daily cap: the message is stored as usual, the topic check is skipped and the record says why.
          const d = clockOnly();
          decision = { ...d, detail: { ...d.detail, rule: d.breaks ? d.detail.rule : 'spend_capped' } };
        } else {
          decision = await detectBreak({ tail, nextText: p.breakText, nextAtIso: p.atIso }, deps.breakModels, rules);
          if (decision.cost?.length) await deps.spend.record(ctx.userId, decision.cost, nowIso);
        }
        // A new thread made by a break takes the id of the message that starts it: a retry of the same
        // send makes the same thread, so a break can never make two.
        const threadId = decision.breaks || !tail ? messageId : tail.threadId;
        if (decision.cost?.length) costUsd += decision.cost.reduce((n, l) => n + l.usd, 0);
        const r = await store(ctx, threadId, messageId, p, body, decision, attempt < TAIL_TRIES ? { threadId: tail?.threadId ?? null } : undefined);
        if (r.outcome === 'tail_moved') continue;
        if (r.outcome === 'mismatch') {
          // Two copies of one send raced and the other chose a different thread first: answer as its replay.
          const again = await threads.tail({ userId: ctx.userId, messageId, context: 1 });
          if (again.outcome === 'ok' && again.existing && again.existing.threadId !== threadId) {
            return finish(ctx, await store(ctx, again.existing.threadId, messageId, p, body, null), p, null);
          }
        }
        const done = finish(ctx, r, p, decision);
        return { ...done, costUsd: Math.max(done.costUsd, costUsd) };
      }
    },
    map: sendMap,
    status: (r) => (r.created ? 201 : 200),
    logCounts: sendCounts,
    // The topic check's model spend also counts against the door kit's per-person cap and shows in the log line.
    cost: (r) => (r.costUsd > 0 ? r.costUsd : undefined),
  }));

  // A named thread: the side list's "new thread" (the phone makes its id) or an older thread. Never breaks.
  router.post('/threads/:id/messages', door({
    name: 'threads.send',
    bucket: 'write',
    request: ThreadMessageBody,
    call: async (ctx, body): Promise<SendResult> => {
      const messageId = checkKey(ctx, body.clientMessageId);
      const p = prepare(ctx, body);
      const manual: BreakDecision = { breaks: true, reason: 'manual', detail: { gapSeconds: null, distance: null, judge: null, rule: 'first' } };
      return finish(ctx, await store(ctx, body.id.toLowerCase(), messageId, p, body, manual), p, null);
    },
    map: sendMap,
    status: (r) => (r.created ? 201 : 200),
    logCounts: sendCounts,
  }));

  router.get('/threads', door({
    name: 'threads.list',
    bucket: 'read',
    request: ListQuery,
    call: async (ctx, query) => {
      const cursor = query.cursor === undefined ? null : decodeCursor(query.cursor);
      if (query.cursor !== undefined && cursor === null) throw new DoorError('invalid_request');
      const limit = query.limit ?? LIST_LIMIT.default;
      const r = await threads.list({ userId: ctx.userId, types: SENT_TYPES, zone: ctx.timeZone, limit, cursor });
      if (r.outcome === 'no_user') throw new DoorError('unauthenticated');
      return { threads: r.threads, limit };
    },
    map: (r): z.infer<typeof ListResponse> => {
      const last = r.threads[r.threads.length - 1];
      return {
        threads: r.threads.map(toSummary),
        nextCursor: r.threads.length === r.limit && last && last.atUs !== null ? encodeCursor({ atUs: last.atUs, id: last.id }) : null,
      };
    },
    logCounts: (r) => ({ events: r.threads.length }),
  }));

  router.get('/threads/:id', door({
    name: 'threads.get',
    bucket: 'read',
    request: GetQuery,
    call: async (ctx, q) => {
      const r = await threads.get({ userId: ctx.userId, threadId: q.id.toLowerCase(), types: SENT_TYPES, zone: ctx.timeZone, limit: q.limit ?? LIST_LIMIT.max, beforePosition: q.before ?? null });
      if (r.outcome === 'no_user') throw new DoorError('unauthenticated');
      if (r.outcome !== 'ok') throw new DoorError('not_found');
      return { thread: r.thread, messages: r.messages };
    },
    map: (r): z.infer<typeof GetResponse> => ({ thread: toSummary(r.thread), messages: r.messages.map(toMessage) }),
    logCounts: (r) => ({ events: r.messages.length }),
  }));

  // Retro's reply to one message. The server reads the stored words; the brain is told the entry
  // (so it saves no second copy) and the thread (so it reads the thread's turns, marked by whose
  // words they are). The reply is saved as a Retro message: never in raw_content.
  router.post('/threads/:id/messages/:mid/reply', door({
    name: 'threads.reply',
    bucket: 'expensive',
    needsSubscription: true,
    request: ReplyParams,
    call: async (ctx, params): Promise<StoredMessage | null> => {
      const threadId = params.id.toLowerCase(), messageId = params.mid.toLowerCase();
      // The path names the message, so the reply is once per message; a key, when sent, must agree.
      if (ctx.idempotencyKey !== null && ctx.idempotencyKey.toLowerCase() !== messageId) throw new DoorError('invalid_request');
      const nowIso = new Date(ctx.now).toISOString();
      const ids = { userId: ctx.userId, threadId, messageId };
      const began = await threads.replyBegin({ ...ids, staleSeconds: IN_FLIGHT_SECONDS, nowIso });
      if (began.outcome === 'not_found') throw new DoorError('not_found');
      if (began.outcome === 'done') return began.reply;
      if (began.outcome === 'pending') {
        throw new DoorError('upstream_timeout', { retryAfterSeconds: Math.max(1, Math.ceil(IN_FLIGHT_SECONDS - began.ageSeconds)) });
      }
      const save = async (reply: ReplyIn) => {
        const f = await threads.replyFinish({ ...ids, reply, nowIso: new Date(ctx.now).toISOString() });
        if (f.outcome === 'not_found') throw new DoorError('not_found');
        return f.reply;
      };
      if (began.outcome === 'stale' && began.startedAtIso) {
        // An earlier attempt may have landed: look by the entry's id (never by text) before calling again.
        const found = await threads.findLanded({ userId: ctx.userId, entryId: began.entryId, sinceIso: new Date(Date.parse(began.startedAtIso) - CLOCK_SLACK_MS).toISOString(), nowIso });
        if (found.state === 'replied') return save(storableReply<ReplyIn>({ text: found.companion.text, intent: 'chat', used: found.companion.used }));
        // Silent only once the brain can no longer be writing (review M1): a turn with no reply yet is still running.
        if (found.state === 'silent') return save({ text: '', intent: 'fyi', used: [] });
        if (found.state === 'running') {
          // B93: a short hint, so the reply is handed over soon after it lands, not at the far end of the brain's limit.
          throw new DoorError('upstream_timeout', { retryAfterSeconds: pollAfterSeconds(BRAIN_MAX_RUN_SECONDS - found.ageSeconds) });
        }
      }
      let brain: { intent?: unknown; reply?: unknown; used?: unknown };
      try {
        brain = await ctx.agent.post('/conversation', {
          userId: ctx.userId, text: began.text, rawContentId: began.entryId,
          thread: { id: threadId, beforePosition: began.position, turns: REPLY_CONTEXT_TURNS },
        }, { timeoutMs: BRAIN_TIMEOUT_MS, retry: 'none' });
      } catch (err) {
        const f = err instanceof AgentCallError ? err.failure : null;
        if (f?.kind === 'http' && f.status === 429) {
          await threads.replyForgetAttempt({ userId: ctx.userId, messageId });
          throw new DoorError('spend_limited', { retryAfterSeconds: SPEND_RETRY_FALLBACK_SECONDS });
        }
        if (f?.kind === 'http' && f.status === 400) {
          await threads.replyForgetAttempt({ userId: ctx.userId, messageId });
        } else if (f?.kind === 'network' || (f?.kind === 'http' && f.status === 503)) {
          // A 503 is the brain refusing before it wrote (thread_unreadable, review 3 L13) or a gateway with
          // no brain behind it. Either way, if no turn landed, the attempt is given back and the next ask calls again.
          const landed = await threads.findLanded({ userId: ctx.userId, entryId: began.entryId, sinceIso: new Date(ctx.now - CLOCK_SLACK_MS).toISOString(), nowIso });
          // Nothing reached the brain: the next ask calls again. Otherwise it stays pending and resolves from its turns.
          if (landed.state === 'none') await threads.replyForgetAttempt({ userId: ctx.userId, messageId });
        }
        // Timeouts and 5xx stay pending: the brain may have written, so the retry resolves from the database first.
        // B4: a timeout says when to look again (the brain is still writing), as the pending answers above do.
        if (f?.kind === 'timeout') throw new DoorError('upstream_timeout', { retryAfterSeconds: pollAfterSeconds(BRAIN_MAX_RUN_SECONDS - BRAIN_TIMEOUT_MS / 1000) });
        throw err;
      }
      const intent = (INTENTS as readonly unknown[]).includes(brain?.intent) ? (brain.intent as ReplyIn['intent']) : 'chat';
      // An unmappable citation or a `used` that isn't a list: stored silent (review 5 M6).
      return save(storableReply<ReplyIn>({ text: typeof brain?.reply === 'string' ? brain.reply : '', intent, used: brain?.used }));
    },
    map: (reply): z.infer<typeof ReplyResponse> => ({ reply: reply ? toMessage(reply) : null }),
  }));
}
