import type { AccessRpcClient } from '../access/store.js';

/**
 * Journal entries in the database (migration 022's functions): one call, one
 * transaction each. Rows come back as the door reads them; the door maps
 * content_type to the contract's kind and processing_status to reading.
 * Errors carry the database code only (a message can carry the words).
 */
export interface StoredEntry {
  id: string;
  contentType: string;
  text: string;
  /** The person's moment (content_date, else created_at), ISO. */
  at: string;
  /** YYYY-MM-DD in the resolved zone. */
  day: string;
  processingStatus: string | null;
  clientEntryId: string | null;
  /** The moment in microseconds since the epoch (exact; the list cursor), when the function gives it. */
  atUs: number | null;
  /** The entry's short title (migration 042), when one has been written; null before, and on a database without 042. */
  title?: string | null;
}

/** What storing a title did: `kept` means the person's own title stayed (the title writer never replaces a rename). */
export type SetTitleOutcome = 'set' | 'kept' | 'not_found' | 'invalid';

/** Where a page starts: strictly before this moment and id, newest first. */
export interface ListCursor {
  atUs: number;
  id: string;
}

export type ListOutcome =
  | { outcome: 'ok'; entries: StoredEntry[] }
  | { outcome: 'no_user' };

export type GetOutcome =
  | { outcome: 'ok'; entry: StoredEntry | null }
  | { outcome: 'no_user' };

export type CreateOutcome =
  | { outcome: 'created'; entry: StoredEntry }
  | { outcome: 'replayed'; entry: StoredEntry }
  | { outcome: 'mismatch' }
  /** The person deleted this entry (migration 034): a late replay of its send must not bring it back. */
  | { outcome: 'deleted' }
  | { outcome: 'no_user' };

export type TodayOutcome =
  | { outcome: 'ok'; date: string; entries: StoredEntry[] }
  | { outcome: 'no_user' };

export interface EntryStore {
  /** `zone` is the validated X-Time-Zone header or null; the function stores it and falls back to the user's, then UTC. */
  create(input: {
    userId: string; clientEntryId: string; contentType: string; text: string; contentDateIso: string;
    requestHash: string; appVersion: string | null; zone: string | null; nowIso: string;
  }): Promise<CreateOutcome>;
  today(input: { userId: string; types: readonly string[]; zone: string | null; nowIso: string; limit: number }): Promise<TodayOutcome>;
  /** Newest first, at most `limit`, before `cursor` when given; `pattern` is an ILIKE pattern with wildcards already escaped, or null. */
  list(input: { userId: string; types: readonly string[]; zone: string | null; limit: number; cursor: ListCursor | null; pattern: string | null }): Promise<ListOutcome>;
  /** The caller's own entry, or null. */
  get(input: { userId: string; id: string; types: readonly string[]; zone: string | null }): Promise<GetOutcome>;
  /** Remembers that this entry was deleted (migration 034), before the brain forgets it; the send's key is read from the row. False when the person has no such entry of these types (nothing written). */
  tombstone(input: { userId: string; id: string; types: readonly string[]; nowIso: string }): Promise<boolean>;
  /** Was this id of this person's deleted through a door? (A repeat DELETE answers 200 for it.) */
  tombstoned(input: { userId: string; id: string }): Promise<boolean>;
  /** Stores a short title on the person's own entry (migration 042). Optional: a store without it gets no titles. */
  setTitle?(input: { userId: string; id: string; types: readonly string[]; title: string; source: 'auto' | 'person' }): Promise<SetTitleOutcome>;
  /**
   * After the brain forgot an entry: removes Retro's thread replies that cited it (migration 041's
   * journal_replies_forget; review H1). 0 on a database without 041. Optional: a store without it removes nothing.
   */
  forgetReplies?(input: { userId: string; id: string }): Promise<number>;
}

/** The function isn't on this database yet (a migration not applied): PostgREST's and Postgres's codes. */
export const MISSING_FUNCTION_CODES = new Set(['PGRST202', '42883']);

function data<T>(fn: string, r: { data: unknown; error: { code?: string } | null }): T {
  if (r.error) throw new Error(`${fn} failed (${r.error.code ?? 'unknown'})`);
  return r.data as T;
}

const str = (v: unknown) => (typeof v === 'string' ? v : null);

function entry(fn: string, raw: unknown): StoredEntry {
  const r = (raw && typeof raw === 'object' ? raw : {}) as Record<string, unknown>;
  const id = str(r.id);
  const contentType = str(r.content_type);
  const text = str(r.content);
  const at = str(r.at);
  const day = str(r.day);
  if (!id || !contentType || text === null || !at || !day) throw new Error(`${fn}: malformed entry`);
  return {
    id, contentType, text, at: new Date(at).toISOString(), day, processingStatus: str(r.processing_status), clientEntryId: str(r.client_entry_id),
    atUs: typeof r.at_us === 'number' && Number.isSafeInteger(r.at_us) ? r.at_us : null,
    title: str(r.title)?.trim() || null,
  };
}

export function supabaseEntryStore(db: AccessRpcClient): EntryStore {
  const call = async <T>(fn: string, args: Record<string, unknown>) => data<T>(fn, await db.rpc(fn, args));
  return {
    async create({ userId, clientEntryId, contentType, text, contentDateIso, requestHash, appVersion, zone, nowIso }) {
      const raw = await call<Record<string, unknown>>('entry_create', {
        p_user: userId, p_client_entry_id: clientEntryId, p_content_type: contentType, p_content: text, p_content_date: contentDateIso,
        p_request_hash: requestHash, p_app_version: appVersion, p_zone: zone, p_now: nowIso,
      });
      if (raw.outcome === 'created' || raw.outcome === 'replayed') return { outcome: raw.outcome, entry: entry('entry_create', raw.entry) };
      if (raw.outcome === 'no_user') return { outcome: 'no_user' };
      if (raw.outcome === 'deleted') return { outcome: 'deleted' };
      return { outcome: 'mismatch' };
    },
    async today({ userId, types, zone, nowIso, limit }) {
      const raw = await call<Record<string, unknown>>('entries_today', { p_user: userId, p_types: [...types], p_zone: zone, p_now: nowIso, p_limit: limit });
      if (raw.outcome === 'no_user') return { outcome: 'no_user' };
      const date = str(raw.date);
      if (!date || !Array.isArray(raw.entries)) throw new Error('entries_today: malformed answer');
      return { outcome: 'ok', date, entries: raw.entries.map((e) => entry('entries_today', e)) };
    },
    async list({ userId, types, zone, limit, cursor, pattern }) {
      const raw = await call<Record<string, unknown>>('entries_list', {
        p_user: userId, p_types: [...types], p_zone: zone, p_limit: limit,
        p_before_us: cursor?.atUs ?? null, p_before_id: cursor?.id ?? null, p_pattern: pattern,
      });
      if (raw.outcome === 'no_user') return { outcome: 'no_user' };
      if (!Array.isArray(raw.entries)) throw new Error('entries_list: malformed answer');
      return { outcome: 'ok', entries: raw.entries.map((e) => entry('entries_list', e)) };
    },
    async get({ userId, id, types, zone }) {
      const raw = await call<Record<string, unknown>>('entry_get', { p_user: userId, p_id: id, p_types: [...types], p_zone: zone });
      if (raw.outcome === 'no_user') return { outcome: 'no_user' };
      return { outcome: 'ok', entry: raw.entry === null || raw.entry === undefined ? null : entry('entry_get', raw.entry) };
    },
    async tombstone({ userId, id, types, nowIso }) {
      return (await call<unknown>('entry_tombstone', { p_user: userId, p_id: id, p_types: [...types], p_now: nowIso })) === true;
    },
    async tombstoned({ userId, id }) {
      return (await call<unknown>('entry_tombstoned', { p_user: userId, p_id: id })) === true;
    },
    async forgetReplies({ userId, id }) {
      const r = await db.rpc('journal_replies_forget', { p_user: userId, p_raw: id });
      if (r.error && MISSING_FUNCTION_CODES.has(r.error.code ?? '')) return 0;
      const n = data<unknown>('journal_replies_forget', r);
      return typeof n === 'number' ? n : 0;
    },
    async setTitle({ userId, id, types, title, source }) {
      const raw = await call<unknown>('entry_set_title', { p_user: userId, p_id: id, p_types: [...types], p_title: title, p_source: source });
      return raw === 'set' || raw === 'kept' || raw === 'not_found' ? raw : 'invalid';
    },
  };
}
