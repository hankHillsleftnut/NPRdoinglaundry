import type { AccessRpcClient } from '../access/store.js';

/**
 * Push tokens in the database (migration 030's functions): one statement each.
 * `register` moves a token held by someone else to the caller; `unregister`
 * deletes only the caller's own rows and never errors for a missing or foreign
 * token. Errors carry the database code only, never the token.
 */
export interface DeviceStore {
  register(userId: string, input: { token: string; environment: 'sandbox' | 'production'; appVersion: string | null }): Promise<void>;
  unregister(userId: string, token: string): Promise<void>;
  /**
   * The phone's zone, kept so quiet hours are the person's own (migration 043). Best effort:
   * registering never fails over it, and before 043 is applied it does nothing.
   */
  rememberZone?(userId: string, timeZone: string): Promise<void>;
}

function check(fn: string, r: { error: { code?: string } | null }): void {
  if (r.error) throw new Error(`${fn} failed (${r.error.code ?? 'unknown'})`);
}

export function supabaseDeviceStore(db: AccessRpcClient): DeviceStore {
  return {
    async register(userId, input) {
      check('device_register', await db.rpc('device_register', { p_user: userId, p_token: input.token, p_environment: input.environment, p_app_version: input.appVersion }));
    },
    async unregister(userId, token) {
      check('device_unregister', await db.rpc('device_unregister', { p_user: userId, p_token: token }));
    },
    async rememberZone(userId, timeZone) {
      try {
        await db.rpc('user_remember_zone', { p_user: userId, p_zone: timeZone });
      } catch { /* best effort */ }
    },
  };
}
