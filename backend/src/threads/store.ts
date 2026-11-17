import type { AccessRpcClient } from '../access/store.js';

/**
 * Journal threads in the database (migration 041's functions; changes 6 and 36).
 * One call, one transaction each. The words of a person's message live in
 * raw_content (once); Retro's replies live only in journal_messages. Errors
 * carry the database code only (a message can carry the words).
 */
export interface StoredMessage {
  id: string;
  threadId: string;
  position: number;
  role: 'person' | 'retro';
  /** The entry behind a person's message. */
  entryId: string | null;
  contentType: string | null;
  text: string;
  url: string | null;
  /** The person's moment (their message) or the moment the reply was saved, ISO. */
  at: string;
  day: string;
  processingStatus: string | null;
  replyTo: string | null;
  intent: 'fyi' | 'question' | 'correction' | 'chat' | null;
  used: unknown[] | null;
  replyState: 'none' | 'pending' | 'done' | 'silent' | null;
  clientSeq: number | null;
}

export type BreakReasonStored = 'first' | 'gap' | 'topic' | 'manual' | 'share' | 'legacy';

export interface ThreadHead {
  id: string;
  breakReason: BreakReasonStored;
  brokeAt: string | null;
}

export interface StoredThread extends ThreadHead {
  title: string | null;
  titleSource: 'auto' | 'person' | null;
  origin: 'journal' | 'share' | 'legacy';
  legacy: boolean;
  at: string;
  atUs: number | null;
  messages: number;
  preview: string | null;
}

export type SendOutcome =
  | { outcome: 'created' | 'replayed' | 'attached'; message: StoredMessage; thread: ThreadHead }
  | { outcome: 'mismatch' | 'deleted' | 'not_found' | 'no_user' | 'tail_moved' };

export type TailOutcome =
  | { outcome: 'ok'; existing: { threadId: string } | null; tail: { threadId: string; lastAtIso: string; recent: string[] } | null }
  | { outcome: 'no_user' };

export type ReplyBegin =
  | { outcome: 'new' | 'stale'; position: number; entryId: string; text: string; startedAtIso: string | null }
  | { outcome: 'pending'; startedAtIso: string; ageSeconds: number }
  | { outcome: 'done'; reply: StoredMessage | null }
  | { outcome: 'not_found' };

export interface ReplyIn { text: string; intent: 'fyi' | 'question' | 'correction' | 'chat'; used: Array<{ kind: string; id: string }> }

/**
 * What the brain's conversation_turns say about one entry (review M1):
 *   none     its turn isn't there: the brain never started (or never got the words)
 *   running  its turn is there and no reply yet, and it is younger than the brain can take: still being written
 *   replied  the reply that answered it (matched by the entry id the brain stamps it with, never by order)
 *   silent   its turn is there, older than the brain can take, and nothing followed: Retro said nothing
 */
export type Landed =
  | { state: 'none' }
  | { state: 'running'; ageSeconds: number }
  | { state: 'replied'; companion: { text: string; used: unknown } }
  | { state: 'silent' };

/** The brain's own limit for one reply (retrospect-agent src/conversation/reply.ts CONVERSE_DEADLINE_MS = 240_000): past it the brain saves nothing. Kept here by hand; if the brain's number moves, this one moves with it (B93). */
export const BRAIN_REPLY_DEADLINE_SECONDS = 240;
/** Longer than the brain's slowest reply, with a minute to spare (review L7). A turn with no reply younger than this may still be running. */
export const BRAIN_MAX_RUN_SECONDS = BRAIN_REPLY_DEADLINE_SECONDS + 60;

export interface ThreadStore {
  send(input: {
    userId: string; threadId: string; messageId: string; contentType: string; text: string; contentDateIso: string;
    requestHash: string; appVersion: string | null; zone: string | null; nowIso: string; clientSeq: number | null;
    origin: 'journal' | 'share'; extra: Record<string, unknown> | null; types: readonly string[];
    breakInfo: { reason: string; detail: Record<string, unknown> } | null;
    /** The journal's tail this send's thread was chosen from (null: there was none). Given, a tail that has moved since answers `tail_moved` and stores nothing. */
    expectedTail?: { threadId: string | null };
  }): Promise<SendOutcome>;
  tail(input: { userId: string; messageId: string; context: number }): Promise<TailOutcome>;
  list(input: { userId: string; types: readonly string[]; zone: string | null; limit: number; cursor: { atUs: number; id: string } | null }): Promise<{ outcome: 'ok'; threads: StoredThread[] } | { outcome: 'no_user' }>;
  get(input: { userId: string; threadId: string; types: readonly string[]; zone: string | null; limit: number; beforePosition: number | null }): Promise<{ outcome: 'ok'; thread: StoredThread; messages: StoredMessage[] } | { outcome: 'not_found' | 'no_user' }>;
  replyBegin(input: { userId: string; threadId: string; messageId: string; staleSeconds: number; nowIso: string }): Promise<ReplyBegin>;
  replyFinish(input: { userId: string; threadId: string; messageId: string; reply: ReplyIn; nowIso: string }): Promise<{ outcome: 'done'; reply: StoredMessage | null } | { outcome: 'not_found' }>;
  replyForgetAttempt(input: { userId: string; messageId: string }): Promise<void>;
  /** Did the brain store a turn for this entry at or after `sinceIso`? (its conversation_turns, by entry id, never by text) */
  /** `sinceIso` is kept for callers; the lookup is by entry id. */
  findLanded(input: { userId: string; entryId: string; sinceIso: string; nowIso: string }): Promise<Landed>;
}

type DbResult = { data: unknown; error: { code?: string } | null };
interface TurnsQuery extends PromiseLike<DbResult> {
  eq(column: string, value: unknown): TurnsQuery;
  gte(column: string, value: unknown): TurnsQuery;
  order(column: string, opts: { ascending: boolean }): TurnsQuery;
  limit(n: number): TurnsQuery;
}
export interface ThreadDbClient extends AccessRpcClient {
  from(table: string): { select(columns: string): TurnsQuery };
}

function data<T>(fn: string, r: DbResult): T {
  if (r.error) throw new Error(`${fn} failed (${r.error.code ?? 'unknown'})`);
  return r.data as T;
}
const isObject = (v: unknown): v is Record<string, unknown> => v !== null && typeof v === 'object' && !Array.isArray(v);
const str = (v: unknown) => (typeof v === 'string' ? v : null);
const num = (v: unknown) => (typeof v === 'number' && Number.isFinite(v) ? v : typeof v === 'string' && /^\d+$/.test(v) ? Number(v) : null);
const iso = (v: unknown) => { const s = str(v); return s && !Number.isNaN(Date.parse(s)) ? new Date(s).toISOString() : null; };

const INTENTS = new Set(['fyi', 'question', 'correction', 'chat']);
const REPLY_STATES = new Set(['none', 'pending', 'done', 'silent']);
const REASONS = new Set(['first', 'gap', 'topic', 'manual', 'share', 'legacy']);

export function message(fn: string, raw: unknown): StoredMessage {
  const r = isObject(raw) ? raw : {};
  const id = str(r.id), threadId = str(r.thread_id), role = str(r.role), text = str(r.text), at = iso(r.at), day = str(r.day), position = num(r.position);
  if (!id || !threadId || (role !== 'person' && role !== 'retro') || text === null || !at || !day || position === null) throw new Error(`${fn}: malformed message`);
  return {
    id, threadId, position, role, entryId: str(r.entry_id), contentType: str(r.content_type), text, url: str(r.url), at, day,
    processingStatus: str(r.processing_status), replyTo: str(r.reply_to),
    intent: INTENTS.has(String(r.intent)) ? r.intent as StoredMessage['intent'] : null,
    used: Array.isArray(r.used) ? r.used : null,
    replyState: REPLY_STATES.has(String(r.reply_state)) ? r.reply_state as StoredMessage['replyState'] : null,
    clientSeq: num(r.client_seq),
  };
}

function head(fn: string, raw: unknown): ThreadHead {
  const r = isObject(raw) ? raw : {};
  const id = str(r.id);
  if (!id || !REASONS.has(String(r.break_reason))) throw new Error(`${fn}: malformed thread`);
  return { id, breakReason: r.break_reason as BreakReasonStored, brokeAt: iso(r.broke_at) };
}

function thread(fn: string, raw: unknown): StoredThread {
  const r = isObject(raw) ? raw : {};
  const h = head(fn, raw);
  const at = iso(r.at);
  const origin = str(r.origin);
  if (!at || (origin !== 'journal' && origin !== 'share' && origin !== 'legacy')) throw new Error(`${fn}: malformed thread`);
  return {
    ...h, title: str(r.title), titleSource: r.title_source === 'auto' || r.title_source === 'person' ? r.title_source : null,
    origin, legacy: r.legacy === true, at, atUs: typeof r.at_us === 'number' && Number.isSafeInteger(r.at_us) ? r.at_us : null,
    messages: num(r.messages) ?? 0, preview: str(r.preview),
  };
}

export function supabaseThreadStore(db: ThreadDbClient): ThreadStore {
  const call = async <T>(fn: string, args: Record<string, unknown>) => data<T>(fn, await db.rpc(fn, args));
  return {
    async send(i) {
      const raw = await call<Record<string, unknown>>('thread_send', {
        p_user: i.userId, p_thread: i.threadId, p_message_id: i.messageId, p_content_type: i.contentType, p_content: i.text,
        p_content_date: i.contentDateIso, p_request_hash: i.requestHash, p_app_version: i.appVersion, p_zone: i.zone, p_now: i.nowIso,
        p_client_seq: i.clientSeq, p_origin: i.origin, p_extra: i.extra, p_types: [...i.types], p_break: i.breakInfo,
        ...(i.expectedTail ? { p_tail: { expected: i.expectedTail.threadId } } : {}),
      });
      if (raw.outcome === 'created' || raw.outcome === 'replayed' || raw.outcome === 'attached') {
        return { outcome: raw.outcome, message: message('thread_send', raw.message), thread: head('thread_send', raw.thread) };
      }
      if (raw.outcome === 'deleted' || raw.outcome === 'not_found' || raw.outcome === 'no_user' || raw.outcome === 'tail_moved') return { outcome: raw.outcome };
      return { outcome: 'mismatch' };
    },
    async tail({ userId, messageId, context }) {
      const raw = await call<Record<string, unknown>>('journal_tail', { p_user: userId, p_message_id: messageId, p_context: context });
      if (raw.outcome === 'no_user') return { outcome: 'no_user' };
      const ex = isObject(raw.existing) ? str(raw.existing.thread_id) : null;
      const t = isObject(raw.tail) ? raw.tail : null;
      const tailOut = t && str(t.thread_id) && iso(t.last_at)
        ? { threadId: str(t.thread_id)!, lastAtIso: iso(t.last_at)!, recent: Array.isArray(t.recent) ? t.recent.filter((x): x is string => typeof x === 'string') : [] }
        : null;
      return { outcome: 'ok', existing: ex ? { threadId: ex } : null, tail: tailOut };
    },
    async list({ userId, types, zone, limit, cursor }) {
      const raw = await call<Record<string, unknown>>('threads_list', {
        p_user: userId, p_types: [...types], p_zone: zone, p_limit: limit, p_before_us: cursor?.atUs ?? null, p_before_id: cursor?.id ?? null,
      });
      if (raw.outcome === 'no_user') return { outcome: 'no_user' };
      if (!Array.isArray(raw.threads)) throw new Error('threads_list: malformed answer');
      return { outcome: 'ok', threads: raw.threads.map((t) => thread('threads_list', t)) };
    },
    async get({ userId, threadId, types, zone, limit, beforePosition }) {
      const raw = await call<Record<string, unknown>>('thread_get', { p_user: userId, p_thread: threadId, p_types: [...types], p_zone: zone, p_limit: limit, p_before_position: beforePosition });
      if (raw.outcome === 'not_found' || raw.outcome === 'no_user') return { outcome: raw.outcome };
      if (!Array.isArray(raw.messages)) throw new Error('thread_get: malformed answer');
      return { outcome: 'ok', thread: thread('thread_get', raw.thread), messages: raw.messages.map((m) => message('thread_get', m)) };
    },
    async replyBegin({ userId, threadId, messageId, staleSeconds, nowIso }) {
      const raw = await call<Record<string, unknown>>('thread_reply_begin', { p_user: userId, p_thread: threadId, p_message: messageId, p_stale_seconds: staleSeconds, p_now: nowIso });
      switch (raw.outcome) {
        case 'new': case 'stale': {
          const position = num(raw.position), entryId = str(raw.entry_id), text = str(raw.text);
          if (position === null || !entryId || text === null) throw new Error('thread_reply_begin: malformed answer');
          return { outcome: raw.outcome, position, entryId, text, startedAtIso: iso(raw.started_at) };
        }
        case 'pending': {
          const at = iso(raw.started_at);
          if (!at || typeof raw.age_seconds !== 'number') throw new Error('thread_reply_begin: malformed pending');
          return { outcome: 'pending', startedAtIso: at, ageSeconds: raw.age_seconds };
        }
        case 'done': return { outcome: 'done', reply: raw.reply == null ? null : message('thread_reply_begin', raw.reply) };
        default: return { outcome: 'not_found' };
      }
    },
    async replyFinish({ userId, threadId, messageId, reply, nowIso }) {
      const raw = await call<Record<string, unknown>>('thread_reply_finish', { p_user: userId, p_thread: threadId, p_message: messageId, p_reply: reply, p_now: nowIso });
      if (raw.outcome !== 'done') return { outcome: 'not_found' };
      return { outcome: 'done', reply: raw.reply == null ? null : message('thread_reply_finish', raw.reply) };
    },
    async replyForgetAttempt({ userId, messageId }) {
      await call<unknown>('thread_reply_forget_attempt', { p_user: userId, p_message: messageId });
    },
    async findLanded({ userId, entryId, nowIso }) {
      // By the entry id, with no time window: a turn from any earlier attempt counts (review M1).
      const rows = data<unknown>('conversation_turns lookup', await db.from('conversation_turns')
        .select('role,text,used,raw_content_id,created_at').eq('user_id', userId).eq('raw_content_id', entryId).order('created_at', { ascending: true }).limit(20));
      const turns = Array.isArray(rows) ? rows.filter(isObject) : [];
      const person = turns.find((t) => t.role === 'person');
      if (!person) return { state: 'none' };
      // The brain (BR1) stamps its reply with the entry it answers. A reply without the stamp can't be told from
      // another message's, so it is never taken: no stamped reply is `running` or `silent` (the brain deploys first).
      const reply = turns.find((t) => t.role === 'companion');
      if (reply && typeof reply.text === 'string') return { state: 'replied', companion: { text: reply.text, used: reply.used } };
      const started = new Date(person.created_at as string).getTime();
      const ageSeconds = Number.isFinite(started) ? Math.max(0, (Date.parse(nowIso) - started) / 1000) : Infinity;
      return ageSeconds < BRAIN_MAX_RUN_SECONDS ? { state: 'running', ageSeconds } : { state: 'silent' };
    },
  };
}
