import { DoorError } from '../doors/errors.js';
import { check, type RpcClient } from '../sessions/store.js';
import { supabaseDeletionStore } from './store.js';

export interface AccountSummaryData {
  signedInWith: 'apple';
  plan: null;
  memberSince: string | null;
  briefEnabled: boolean;
  deletion: { needsAppleConfirmation: boolean };
}

export interface AccountSummary {
  read(userId: string): Promise<AccountSummaryData>;
}

export interface AccountSummaryDbClient extends Pick<RpcClient, 'rpc'> {
  from(table: string): {
    select(columns: string): {
      eq(column: string, value: string): {
        maybeSingle(): PromiseLike<{ data: unknown; error: { code?: string } | null }>;
      };
    };
  };
}

/** Reads only the summary columns and migration 028's read-only prepare RPC. */
export function supabaseAccountSummary(db: AccountSummaryDbClient, opts: { appleRevokeEnabled: boolean }): AccountSummary {
  const deletion = supabaseDeletionStore(db);
  return {
    async read(userId) {
      const row = check<{ created_at: string | Date | null; daily_brief_enabled: boolean } | null>(
        'account summary', await db.from('users').select('created_at, daily_brief_enabled').eq('id', userId).maybeSingle(),
      );
      if (!row) throw new DoorError('unauthenticated');
      const prepared = await deletion.prepare(userId);
      if (prepared.outcome === 'no_user') throw new DoorError('unauthenticated');
      return {
        signedInWith: 'apple',
        plan: null,
        memberSince: row.created_at === null ? null : new Date(row.created_at).toISOString(),
        briefEnabled: row.daily_brief_enabled,
        deletion: {
          needsAppleConfirmation: opts.appleRevokeEnabled && !prepared.hasAppleToken && prepared.deletionId === null,
        },
      };
    },
  };
}
