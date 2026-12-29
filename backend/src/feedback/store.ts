import type { SupabaseClient } from '@supabase/supabase-js';

/** Feedback in the database (migration 052). Errors carry the code only, never the words. */
export interface FeedbackInput {
  id: string;
  about: 'problem' | 'idea' | 'love' | null;
  words: string;
  screen: string | null;
  appVersion: string | null;
}

export interface FeedbackRow extends FeedbackInput {
  userId: string;
  createdAt: string;
  handledAt: string | null;
}

export interface FeedbackStore {
  /** `taken`: the id is someone else's, or this person's with other words. The same message again is `kept`. */
  keep(userId: string, input: FeedbackInput): Promise<'kept' | 'taken'>;
  /** Newest first. */
  list(filter: { open: boolean; limit: number }): Promise<FeedbackRow[]>;
  /** Marks a message read; false when there is no such message. */
  handled(id: string, atIso: string | null): Promise<boolean>;
}

const fail = (what: string, error: { code?: string }): never => {
  throw new Error(`feedback ${what} failed (${error.code ?? 'unknown'})`);
};
const COLUMNS = 'id, user_id, about, words, screen, app_version, created_at, handled_at';

export function supabaseFeedbackStore(db: SupabaseClient): FeedbackStore {
  return {
    async keep(userId, input) {
      const { error } = await db.from('feedback').insert({
        id: input.id, user_id: userId, about: input.about, words: input.words, screen: input.screen, app_version: input.appVersion,
      });
      if (!error) return 'kept';
      if (error.code !== '23505') return fail('insert', error);
      const found = await db.from('feedback').select('id').eq('id', input.id).eq('user_id', userId).eq('words', input.words).maybeSingle();
      if (found.error) return fail('read', found.error);
      return found.data ? 'kept' : 'taken';
    },
    async list({ open, limit }) {
      let query = db.from('feedback').select(COLUMNS).order('created_at', { ascending: false }).limit(limit);
      if (open) query = query.is('handled_at', null);
      const { data, error } = await query;
      if (error) return fail('list', error);
      return (data ?? []).map((r) => ({
        id: r.id, userId: r.user_id, about: r.about, words: r.words, screen: r.screen, appVersion: r.app_version, createdAt: r.created_at, handledAt: r.handled_at,
      }));
    },
    async handled(id, atIso) {
      const { data, error } = await db.from('feedback').update({ handled_at: atIso }).eq('id', id).select('id');
      if (error) return fail('update', error);
      return (data ?? []).length > 0;
    },
  };
}
