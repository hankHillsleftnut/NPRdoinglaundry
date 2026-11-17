import type { AccessRpcClient } from '../access/store.js';

/** Which kinds Retro may send (contract 07 §5.4). No row means all on. */
export interface NotificationPreferences { briefReady: boolean; episodeReady: boolean; questions: boolean; checkIns: boolean }

export interface NotificationPreferenceStore {
  get(userId: string): Promise<NotificationPreferences>;
  /** Any subset; an absent switch stays as it is. Answers the full set. */
  set(userId: string, change: Partial<NotificationPreferences>): Promise<NotificationPreferences>;
}

function shape(fn: string, r: { data: unknown; error: { code?: string } | null }): NotificationPreferences {
  if (r.error) throw new Error(`${fn} failed (${r.error.code ?? 'unknown'})`);
  const d = (r.data ?? {}) as Record<string, unknown>;
  return { briefReady: d.briefReady !== false, episodeReady: d.episodeReady !== false, questions: d.questions !== false, checkIns: d.checkIns !== false };
}

export function supabaseNotificationPreferenceStore(db: AccessRpcClient): NotificationPreferenceStore {
  return {
    async get(userId) {
      return shape('notification_preferences_json', await db.rpc('notification_preferences_json', { p_user: userId }));
    },
    async set(userId, c) {
      return shape('notification_preferences_set', await db.rpc('notification_preferences_set', {
        p_user: userId, p_brief_ready: c.briefReady ?? null, p_episode_ready: c.episodeReady ?? null, p_questions: c.questions ?? null, p_check_ins: c.checkIns ?? null,
      }));
    },
  };
}
