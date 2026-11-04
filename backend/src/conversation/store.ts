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
  | { outcome: 'done'; reply: ConversationReply }
  /** Someone holds the key: `ageSeconds` since it started, `startedAtIso` for the recovery lookup. */
  | { outcome: 'pending'; startedAtIso: string; ageSeconds: number }
  | { outcome: 'no_user' };

/** The turns that followed the person's words, as the brain stored them. */
export type Landed =
  | { landed: false }
  | { landed: true; companion: { text: string; used: unknown } | null };

export interface ConversationStore {
  begin(input: { userId: string; clientTurnId: string; textHash: string; nowIso: string }): Promise<BeginOutcome>;
  /** pending -> done with the reply; false when no pending row was changed. */
  finish(input: { userId: string; clientTurnId: string; reply: ConversationReply; nowIso: string }): Promise<boolean>;
  /** Deletes the pending attempt, so the retry calls the brain again. */
  forgetAttempt(input: { userId: string; clientTurnId: string }): Promise<void>;
  /** Did this person's `text` land in `conversation_turns` at or after `sinceIso`? One owner-scoped select. */
  findLanded(input: { userId: string; text: string; sinceIso: string }): Promise<Landed>;
}

type DbResult = { data: unknown; error: { code?: string } | null };

interface TurnsQuery extends PromiseLike<DbResult> {
  eq(column: string, value: unknown): TurnsQuery;
  gte(column: string, value: unknown): TurnsQuery;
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

export function supabaseConversationStore(db: ConversationDbClient): ConversationStore {
  return {
    async begin({ userId, clientTurnId, textHash, nowIso }) {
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
    async findLanded({ userId, text, sinceIso }) {
      const rows = data<unknown>('conversation_turns lookup', await db.from('conversation_turns')
        .select('role,text,used,created_at').eq('user_id', userId).gte('created_at', sinceIso).order('created_at', { ascending: true }).limit(LOOKUP_LIMIT));
      const turns = Array.isArray(rows) ? rows.filter(isObject) : [];
      const at = turns.findIndex((t) => t.role === 'person' && t.text === text);
      if (at < 0) return { landed: false };
      const next = turns[at + 1];
      return { landed: true, companion: next && next.role === 'companion' && typeof next.text === 'string' ? { text: next.text, used: next.used } : null };
    },
  };
}
