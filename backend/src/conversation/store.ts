/**
 * What the conversation door keeps (BE.conversation; migration 031): one row
 * per (person, clientTurnId) saying whether the brain has been asked and what
 * it answered, so an outbox retry never sends the words twice. The row holds a
 * hash of the text and the reply the app was given; never the text itself.
 *
 * Recovery reads the brain's `conversation_turns` (retrospect-agent migration
 * 150) in the shared database, owner-scoped: did the person's words land?
 */
export interface ConversationReply {
  text: string;
  intent: 'fyi' | 'question' | 'correction' | 'chat';
  used: Array<{ kind: 'entry' | 'fact' | 'answer' | 'pattern' | 'saved' | 'turn'; id: string; label?: string }>;
}

export type BeginOutcome =
  | { outcome: 'new' }
  | { outcome: 'mismatch' }
  | { outcome: 'deleted' }
  | { outcome: 'done'; reply: ConversationReply }
  /** Someone holds the key: `ageSeconds` since it started, `startedAtIso` for the recovery lookup. */
  | { outcome: 'pending'; startedAtIso: string; ageSeconds: number }
  | { outcome: 'no_user' };

/** A marked attempt still waiting, or a completed reply (including confirmed silence). */
export type Landed =
  | { landed: false }
  | { landed: true; state: 'pending'; rawContentId: string | null }
  | { landed: true; state: 'complete'; companion: { text: string; used: unknown } | null };

export interface ConversationStore {
  begin(input: { userId: string; clientTurnId: string; textHash: string; nowIso: string }): Promise<BeginOutcome>;
  /** pending -> done with the reply; false when no pending row was changed. */
  finish(input: { userId: string; clientTurnId: string; reply: ConversationReply; nowIso: string }): Promise<boolean>;
  /** Deletes the pending attempt, so the retry calls the brain again. */
  forgetAttempt(input: { userId: string; clientTurnId: string }): Promise<void>;
  /** Exact owner/key completion first (brain165); only unmarked legacy turns use the text/time fallback. */
  findLanded(input: { userId: string; clientTurnId: string; text: string; sinceIso: string }): Promise<Landed>;
}

type DbResult = { data: unknown; error: { code?: string } | null };

interface TurnsQuery extends PromiseLike<DbResult> {
  eq(column: string, value: unknown): TurnsQuery;
  gte(column: string, value: unknown): TurnsQuery;
  ilike(column: string, value: string): TurnsQuery;
  order(column: string, opts: { ascending: boolean }): TurnsQuery;
  limit(n: number): TurnsQuery;
}

export interface ConversationDbClient {
  rpc(fn: string, args: Record<string, unknown>): PromiseLike<DbResult>;
  from(table: string): { select(columns: string): TurnsQuery };
}

/** How many turns after `since` the recovery reads: the person's words and the reply sit next to each other. */
const LOOKUP_LIMIT = 200;

function data<T>(fn: string, r: DbResult): T {
  if (r.error) throw new Error(`${fn} failed (${r.error.code ?? 'unknown'})`);
  return r.data as T;
}

const isObject = (v: unknown): v is Record<string, unknown> => v !== null && typeof v === 'object' && !Array.isArray(v);

/** Completed attempts sort first before the bound: a newer failed retry cannot hide an earlier finished one. */
async function markedLanded(db: ConversationDbClient, userId: string, clientTurnId: string): Promise<Landed | null> {
  const rows = data<unknown>('conversation_turns marker lookup', await db.from('conversation_turns')
    .select('reply_state,reply_turn_id,raw_content_id').eq('user_id', userId).eq('role', 'person').eq('client_turn_id', clientTurnId)
    .order('reply_state', { ascending: true }).order('created_at', { ascending: false }).order('id', { ascending: false }).limit(1));
  if (!Array.isArray(rows)) throw new Error('conversation_turns marker lookup: malformed answer');
  if (rows.length === 0) return null;
  const marker = rows[0];
  if (!isObject(marker)) throw new Error('conversation_turns marker lookup: malformed marker');
  if (marker.reply_state === 'pending') {
    const rawContentId = marker.raw_content_id;
    if (rawContentId === null) return { landed: true, state: 'pending', rawContentId: null };
    if (typeof rawContentId !== 'string') throw new Error('conversation_turns marker lookup: malformed raw link');
    const entries = data<unknown>('conversation_turns raw link lookup', await db.from('raw_content')
      .select('id').eq('user_id', userId).eq('id', rawContentId).limit(1));
    if (!Array.isArray(entries) || entries.length !== 1) throw new Error('conversation_turns raw link lookup: entry unavailable');
    return { landed: true, state: 'pending', rawContentId };
  }
  if (marker.reply_state !== 'complete') throw new Error('conversation_turns marker lookup: incomplete marker');
  if (marker.reply_turn_id === null) return { landed: true, state: 'complete', companion: null };
  if (typeof marker.reply_turn_id !== 'string') throw new Error('conversation_turns marker lookup: malformed reply pointer');
  const replies = data<unknown>('conversation_turns reply lookup', await db.from('conversation_turns')
    .select('text,used').eq('user_id', userId).eq('role', 'companion').eq('id', marker.reply_turn_id).limit(1));
  if (!Array.isArray(replies) || !isObject(replies[0]) || typeof replies[0].text !== 'string') {
    // A non-null but unavailable pointer is not proof of silence. A racing forget is safe to retry: its FK
    // sets the marker's pointer NULL, which the next lookup can confirm without another model call.
    throw new Error('conversation_turns reply lookup: reply unavailable');
  }
  return { landed: true, state: 'complete', companion: { text: replies[0].text, used: replies[0].used } };
}

export function supabaseConversationStore(db: ConversationDbClient): ConversationStore {
  return {
    async begin({ userId, clientTurnId, textHash, nowIso }) {
      // A completed forget may remove both brain markers and the replay row. The old key must stay deleted,
      // even when an older client's retry omits entryId. UUID keys have no ILIKE wildcard characters; ignore
      // case so historical metadata agrees with044's lower(v_key) replay-row deletion.
      const tombstones = data<unknown>('entry_tombstones lookup', await db.from('entry_tombstones')
        .select('entry_id').eq('user_id', userId).ilike('client_entry_id', clientTurnId).limit(1));
      if (!Array.isArray(tombstones)) throw new Error('entry_tombstones lookup: malformed answer');
      if (tombstones.length > 0) return { outcome: 'deleted' };
      const raw = data<unknown>('conversation_send_begin', await db.rpc('conversation_send_begin', {
        p_user: userId, p_client_turn_id: clientTurnId, p_text_hash: textHash, p_now: nowIso,
      }));
      if (!isObject(raw)) throw new Error('conversation_send_begin: malformed answer');
      switch (raw.outcome) {
        case 'new': return { outcome: 'new' };
        case 'mismatch': return { outcome: 'mismatch' };
        case 'no_user': return { outcome: 'no_user' };
        case 'done':
          if (!isObject(raw.reply) || typeof raw.reply.text !== 'string') throw new Error('conversation_send_begin: malformed reply');
          return { outcome: 'done', reply: raw.reply as unknown as ConversationReply };
        case 'pending': {
          const at = typeof raw.started_at === 'string' ? Date.parse(raw.started_at) : NaN;
          if (!Number.isFinite(at) || typeof raw.age_seconds !== 'number') throw new Error('conversation_send_begin: malformed pending');
          return { outcome: 'pending', startedAtIso: new Date(at).toISOString(), ageSeconds: raw.age_seconds };
        }
        default: throw new Error('conversation_send_begin: unknown outcome');
      }
    },
    async finish({ userId, clientTurnId, reply, nowIso }) {
      return data<unknown>('conversation_send_finish', await db.rpc('conversation_send_finish', {
        p_user: userId, p_client_turn_id: clientTurnId, p_reply: reply, p_now: nowIso,
      })) === true;
    },
    async forgetAttempt({ userId, clientTurnId }) {
      data<unknown>('conversation_send_forget_attempt', await db.rpc('conversation_send_forget_attempt', { p_user: userId, p_client_turn_id: clientTurnId }));
    },
    async findLanded({ userId, clientTurnId, text, sinceIso }) {
      const marked = await markedLanded(db, userId, clientTurnId);
      if (marked) return marked;
      const rows = data<unknown>('conversation_turns lookup', await db.from('conversation_turns')
        .select('role,text,used,created_at,client_turn_id,reply_state').eq('user_id', userId).gte('created_at', sinceIso)
        .order('created_at', { ascending: true }).limit(LOOKUP_LIMIT));
      const turns = Array.isArray(rows) ? rows.filter(isObject) : [];
      const at = turns.findIndex((t) => t.role === 'person' && t.text === text && t.client_turn_id === null && t.reply_state === null);
      if (at < 0) return { landed: false };
      const next = turns[at + 1];
      return { landed: true, state: 'complete', companion: next && next.role === 'companion' && typeof next.text === 'string' ? { text: next.text, used: next.used } : null };
    },
  };
}
