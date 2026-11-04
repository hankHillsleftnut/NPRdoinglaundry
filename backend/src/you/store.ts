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
}

export function supabaseYouStore(db: BriefDbClient): YouStore {
  return {
    async owner(kind, id) {
      const table = kind === 'entry' ? 'raw_content' : 'reference_items';
      const columns = kind === 'entry' ? 'id,user_id,content_type' : 'id,user_id';
      const r = await db.from(table).select(columns).eq('id', id).maybeSingle();
      if (r.error) throw new Error(`source owner lookup failed (${r.error.code ?? 'unknown'})`);
      return r.data as SourceOwner | null;
    },
  };
}
