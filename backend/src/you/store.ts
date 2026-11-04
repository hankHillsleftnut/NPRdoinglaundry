import type { BriefDbClient } from '../briefs/store.js';

export type SourceKind = 'entry' | 'saved';

/** Only ownership and the entry's via: never read the person's content here. */
export interface SourceOwner {
  id: string;
  user_id: string;
  content_type?: string | null;
}

export interface YouStore {
  /** Null when the source does not exist; the door compares user_id before asking the brain. */
  owner(kind: SourceKind, id: string): Promise<SourceOwner | null>;
  /** BE5.ask: `raw_content.content_type` for the caller's own rows among `ids`; an id that is not theirs is absent. */
  contentTypes(userId: string, ids: readonly string[]): Promise<Map<string, string | null>>;
}

/** BriefDbClient plus the `.in` filter the content-type read needs (supabase-js has it). */
interface InFilter extends PromiseLike<{ data: unknown; error: { code?: string } | null }> {
  eq(column: string, value: unknown): InFilter;
  in(column: string, values: readonly unknown[]): InFilter;
}
export function supabaseYouStore(briefDb: BriefDbClient): YouStore {
  const db = briefDb;
  return {
    async owner(kind, id) {
      const table = kind === 'entry' ? 'raw_content' : 'reference_items';
      const columns = kind === 'entry' ? 'id,user_id,content_type' : 'id,user_id';
      const r = await db.from(table).select(columns).eq('id', id).maybeSingle();
      if (r.error) throw new Error(`source owner lookup failed (${r.error.code ?? 'unknown'})`);
      return r.data as SourceOwner | null;
    },
    async contentTypes(userId, ids) {
      const out = new Map<string, string | null>();
      if (ids.length === 0) return out;
      const r = await (db as unknown as { from(t: string): { select(c: string): InFilter } }).from('raw_content').select('id,content_type').eq('user_id', userId).in('id', ids);
      if (r.error) throw new Error(`content types lookup failed (${r.error.code ?? 'unknown'})`);
      for (const row of (r.data ?? []) as Array<{ id: unknown; content_type: unknown }>) {
        out.set(String(row.id), typeof row.content_type === 'string' ? row.content_type : null);
      }
      return out;
    },
  };
}
