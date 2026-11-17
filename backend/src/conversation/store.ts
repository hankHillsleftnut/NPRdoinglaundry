/**
 * What the conversation door keeps (BE.conversation; migration 031): one row
 * per (person, clientTurnId) saying whether the brain has been asked and what
 * it answered, so an outbox retry never sends the words twice. The row holds a
 * hash of the text and the reply the app was given; never the text itself.
 *
 * Recovery reads the brain's `conversation_turns` (retrospect-agent migration
 * 150) in the shared database, owner-scoped: did the person's words land? The
 * client-key marker columns are a later brain migration that may not be applied:
 * a database without them is read the 150 way (text and time), never an error.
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
  /** Someone holds the key: `ageSeconds` since it started, `startedAtIso` for the recovery lookup, `refusals` so far (044). */
  | { outcome: 'pending'; startedAtIso: string; ageSeconds: number; refusals: number }
  | { outcome: 'no_user' };

/** A marked attempt still waiting, or a completed reply (including confirmed silence). */
export type Landed =
  | { landed: false }
  | { landed: true; state: 'pending'; rawContentId: string | null }
  | { landed: true; state: 'complete'; companion: { text: string; used: unknown } | null; /** Read from the brain's own marker for this key: a null companion is then confirmed silence, not a reply still being written. */ exact?: true };

export interface ConversationStore {
  begin(input: { userId: string; clientTurnId: string; textHash: string; nowIso: string }): Promise<BeginOutcome>;
  /** pending -> done with the reply; false when no pending row was changed. */
  finish(input: { userId: string; clientTurnId: string; reply: ConversationReply; nowIso: string }): Promise<boolean>;
  /** Deletes the pending attempt, so the retry calls the brain again. */
  forgetAttempt(input: { userId: string; clientTurnId: string }): Promise<void>;
  /** One more refusal of the pending attempt that will not change by retrying; answers the count so far. */
  refuse(input: { userId: string; clientTurnId: string }): Promise<number>;
  /** Exact owner/key completion first (the brain's marker columns); unmarked turns, and a brain without those columns, use the text/time fallback. */
  findLanded(input: { userId: string; clientTurnId: string; text: string; sinceIso: string }): Promise<Landed>;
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

/**
 * The brain's marker for this key is there but cannot be used: it points at an entry or a reply the
 * person does not have, or its shape is wrong. Reading it again gives the same answer, unlike a
 * database error (`data()` throws a plain Error for those, and they stay retryable).
 */
export class MarkerUnreadableError extends Error {
  constructor(what: string) {
    super(`conversation_turns ${what}`);
    this.name = 'MarkerUnreadableError';
  }
}

/** Postgres undefined_column, and PostgREST's own "column not in the schema cache". */
const MISSING_COLUMN_CODES = new Set(['42703', 'PGRST204']);
const missingColumn = (r: DbResult): boolean => r.error !== null && MISSING_COLUMN_CODES.has(r.error.code ?? '');
/** The brain's schema has no marker columns yet: no send was ever marked, so only the 150 lookup applies. */
const NO_MARKERS = Symbol('no marker columns');

const isObject = (v: unknown): v is Record<string, unknown> => v !== null && typeof v === 'object' && !Array.isArray(v);

/**
 * How long a "no marker columns" answer is trusted before the columns are asked for again (B3). Without it
 * every reply poll paid a failing round trip first, for as long as the brain's marker migration is not applied.
 * Not for ever: the brain's migration can land while this server keeps running.
 */
export const NO_MARKERS_TTL_MS = 5 * 60_000;

/** Completed attempts sort first before the bound: a newer failed retry cannot hide an earlier finished one. */
async function markedLanded(db: ConversationDbClient, userId: string, clientTurnId: string): Promise<Landed | typeof NO_MARKERS | null> {
  const answer = await db.from('conversation_turns')
    .select('reply_state,reply_turn_id,raw_content_id').eq('user_id', userId).eq('role', 'person').eq('client_turn_id', clientTurnId)
    .order('reply_state', { ascending: true }).order('created_at', { ascending: false }).order('id', { ascending: false }).limit(1);
  if (missingColumn(answer)) return NO_MARKERS;
  const rows = data<unknown>('conversation_turns marker lookup', answer);
  if (!Array.isArray(rows)) throw new MarkerUnreadableError('marker lookup: malformed answer');
  if (rows.length === 0) return null;
  const marker = rows[0];
  if (!isObject(marker)) throw new MarkerUnreadableError('marker lookup: malformed marker');
  if (marker.reply_state === 'pending') {
    const rawContentId = marker.raw_content_id;
    if (rawContentId === null) return { landed: true, state: 'pending', rawContentId: null };
    if (typeof rawContentId !== 'string') throw new MarkerUnreadableError('marker lookup: malformed raw link');
    const entries = data<unknown>('conversation_turns raw link lookup', await db.from('raw_content')
      .select('id').eq('user_id', userId).eq('id', rawContentId).limit(1));
    if (!Array.isArray(entries) || entries.length !== 1) throw new MarkerUnreadableError('raw link lookup: entry unavailable');
    return { landed: true, state: 'pending', rawContentId };
  }
  if (marker.reply_state !== 'complete') throw new MarkerUnreadableError('marker lookup: incomplete marker');
  if (marker.reply_turn_id === null) return { landed: true, state: 'complete', companion: null, exact: true };
  if (typeof marker.reply_turn_id !== 'string') throw new MarkerUnreadableError('marker lookup: malformed reply pointer');
  const replies = data<unknown>('conversation_turns reply lookup', await db.from('conversation_turns')
    .select('text,used').eq('user_id', userId).eq('role', 'companion').eq('id', marker.reply_turn_id).limit(1));
  if (!Array.isArray(replies) || !isObject(replies[0]) || typeof replies[0].text !== 'string') {
    // A non-null but unavailable pointer is not proof of silence. A racing forget is safe to retry: its FK
    // sets the marker's pointer NULL, which the next lookup can confirm without another model call.
    throw new MarkerUnreadableError('reply lookup: reply unavailable');
  }
  return { landed: true, state: 'complete', companion: { text: replies[0].text, used: replies[0].used }, exact: true };
}

export function supabaseConversationStore(db: ConversationDbClient, opts: { now?: () => number } = {}): ConversationStore {
  const now = opts.now ?? Date.now;
  /** When the marker columns were last found missing; null while they are there, or not yet asked for. */
  let noMarkersAt: number | null = null;
  const markersKnownMissing = () => noMarkersAt !== null && now() - noMarkersAt < NO_MARKERS_TTL_MS;
  return {
    async begin({ userId, clientTurnId, textHash, nowIso }) {
      // The tombstone check is inside conversation_send_begin (044), under the lock entry_tombstone holds:
      // a deleted entry's key answers 'deleted' there, so a delete that is committing cannot be missed.
      const raw = data<unknown>('conversation_send_begin', await db.rpc('conversation_send_begin', {
        p_user: userId, p_client_turn_id: clientTurnId, p_text_hash: textHash, p_now: nowIso,
      }));
      if (!isObject(raw)) throw new Error('conversation_send_begin: malformed answer');
      switch (raw.outcome) {
        case 'new': return { outcome: 'new' };
        case 'mismatch': return { outcome: 'mismatch' };
        case 'no_user': return { outcome: 'no_user' };
        case 'deleted': return { outcome: 'deleted' };
        case 'done':
          if (!isObject(raw.reply) || typeof raw.reply.text !== 'string') throw new Error('conversation_send_begin: malformed reply');
          return { outcome: 'done', reply: raw.reply as unknown as ConversationReply };
        case 'pending': {
          const at = typeof raw.started_at === 'string' ? Date.parse(raw.started_at) : NaN;
          if (!Number.isFinite(at) || typeof raw.age_seconds !== 'number') throw new Error('conversation_send_begin: malformed pending');
          return { outcome: 'pending', startedAtIso: new Date(at).toISOString(), ageSeconds: raw.age_seconds, refusals: typeof raw.refusals === 'number' ? raw.refusals : 0 };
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
    async refuse({ userId, clientTurnId }) {
      const count = data<unknown>('conversation_send_refused', await db.rpc('conversation_send_refused', { p_user: userId, p_client_turn_id: clientTurnId }));
      if (typeof count !== 'number') throw new Error('conversation_send_refused: malformed answer');
      return count;
    },
    async findLanded({ userId, clientTurnId, text, sinceIso }) {
      let marked: Awaited<ReturnType<typeof markedLanded>> = NO_MARKERS;
      if (!markersKnownMissing()) {
        marked = await markedLanded(db, userId, clientTurnId);
        noMarkersAt = marked === NO_MARKERS ? now() : null;
      }
      if (marked !== null && marked !== NO_MARKERS) return marked;
      const lookup = (columns: string) => db.from('conversation_turns').select(columns).eq('user_id', userId).gte('created_at', sinceIso)
        .order('created_at', { ascending: true }).limit(LOOKUP_LIMIT);
      let hasMarkers = marked !== NO_MARKERS;
      let answer = hasMarkers ? await lookup('role,text,used,created_at,client_turn_id,reply_state') : null;
      if (answer === null || missingColumn(answer)) {
        hasMarkers = false;
        answer = await lookup('role,text,used,created_at');
      }
      const rows = data<unknown>('conversation_turns lookup', answer);
      const turns = Array.isArray(rows) ? rows.filter(isObject) : [];
      // A marked turn belongs to its own key's lookup above; without the columns no turn is marked.
      const unmarked = (t: Record<string, unknown>) => !hasMarkers || (t.client_turn_id === null && t.reply_state === null);
      const at = turns.findIndex((t) => t.role === 'person' && t.text === text && unmarked(t));
      if (at < 0) return { landed: false };
      const next = turns[at + 1];
      return { landed: true, state: 'complete', companion: next && next.role === 'companion' && typeof next.text === 'string' ? { text: next.text, used: next.used } : null };
    },
  };
}
