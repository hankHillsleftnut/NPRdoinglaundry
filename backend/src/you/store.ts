/**
 * What the You doors read from the shared database (BE5.ask; BE5.source adds
 * its method here). Owner-scoped: the SQL carries `user_id`, so another
 * person's id is simply absent from the answer, never a row.
 */
export interface YouStore {
  /** `raw_content.content_type` for the caller's own rows among `ids`; an id that is not theirs is absent. */
  contentTypes(userId: string, ids: readonly string[]): Promise<Map<string, string | null>>;
}

/** The slice of supabase-js this store uses. */
interface YouFilter extends PromiseLike<{ data: unknown; error: { code?: string } | null }> {
  eq(column: string, value: unknown): YouFilter;
  in(column: string, values: readonly unknown[]): YouFilter;
}
export interface YouDbClient { from(table: string): { select(columns: string): YouFilter } }

export function supabaseYouStore(db: YouDbClient): YouStore {
  return {
    async contentTypes(userId, ids) {
      const out = new Map<string, string | null>();
      if (ids.length === 0) return out;
      const r = await db.from('raw_content').select('id,content_type').eq('user_id', userId).in('id', ids);
      if (r.error) throw new Error(`content types lookup failed (${r.error.code ?? 'unknown'})`);
      for (const row of (r.data ?? []) as Array<{ id: unknown; content_type: unknown }>) {
        out.set(String(row.id), typeof row.content_type === 'string' ? row.content_type : null);
      }
      return out;
    },
  };
}
