import type { AccessRpcClient } from '../access/store.js';
import type { CreateOutcome, EntryStore, StoredEntry } from '../entries/store.js';

export interface ShareStore {
  create(input: Omit<Parameters<EntryStore['create']>[0], 'contentType'> & {
    extra: { url?: string; goal_id?: string; goal_choice: 'kept' | 'changed' | 'none' };
  }): Promise<CreateOutcome>;
  ownsGoal(userId: string, goalId: string): Promise<boolean>;
}

/** One goals select, constrained by both id and owner, plus the atomic create RPC. */
export interface ShareDbClient extends AccessRpcClient {
  from(table: string): { select(columns: string): {
    eq(column: string, value: string): { eq(column: string, value: string): {
      maybeSingle(): PromiseLike<{ data: { id: string } | null; error: { code?: string } | null }>;
    } };
  } };
}

export function supabaseShareStore(db: ShareDbClient): ShareStore {
  return {
    async ownsGoal(userId, goalId) {
      const r = await db.from('goals').select('id').eq('id', goalId).eq('user_id', userId).maybeSingle();
      if (r.error) throw new Error(`goals lookup failed (${r.error.code ?? 'unknown'})`);
      return r.data !== null;
    },
    async create({ userId, clientEntryId, text, contentDateIso, requestHash, appVersion, zone, nowIso, extra }) {
      const r = await db.rpc('share_create', {
        p_user: userId, p_client_entry_id: clientEntryId, p_content: text, p_content_date: contentDateIso,
        p_request_hash: requestHash, p_app_version: appVersion, p_zone: zone, p_now: nowIso, p_extra: extra,
      });
      if (r.error) throw new Error(`share_create failed (${r.error.code ?? 'unknown'})`);
      const raw = r.data as { outcome: string; entry?: Record<string, unknown> };
      if (raw.outcome === 'no_user' || raw.outcome === 'mismatch') return { outcome: raw.outcome };
      const e = raw.entry;
      if ((raw.outcome !== 'created' && raw.outcome !== 'replayed') || !e || typeof e.id !== 'string' ||
        typeof e.content_type !== 'string' || typeof e.content !== 'string' || typeof e.at !== 'string' || typeof e.day !== 'string') {
        throw new Error('share_create: malformed entry');
      }
      const entry: StoredEntry = {
        id: e.id, contentType: e.content_type, text: e.content, at: new Date(e.at).toISOString(), day: e.day,
        processingStatus: typeof e.processing_status === 'string' ? e.processing_status : null,
        clientEntryId: typeof e.client_entry_id === 'string' ? e.client_entry_id : null,
        atUs: typeof e.at_us === 'number' && Number.isSafeInteger(e.at_us) ? e.at_us : null,
      };
      return { outcome: raw.outcome, entry };
    },
  };
}
