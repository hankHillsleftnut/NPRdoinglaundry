import type { AccessRpcClient } from '../access/store.js';
import type { SignedSubscription } from './verify.js';

/** Who has paid (migration 050). Every write is one database function, so two answers arriving together cannot tear a row. */
export type ApplyOutcome = 'applied' | 'stale' | 'other_account' | 'no_account';

export interface CurrentSubscription {
  active: boolean;
  productId: string;
  inTrial: boolean;
  expiresAt: string;
  willRenew: boolean;
  environment: 'production' | 'sandbox';
}

export interface EntitlementStore {
  /** `userId` null: Apple's own message, for whoever holds it, else the account named on the purchase. `renewal` null: the payload did not say. */
  apply(userId: string | null, sub: SignedSubscription, renewal: { willRenew: boolean; graceUntil: Date | null } | null): Promise<ApplyOutcome>;
  /** Null: never paid. Throws `PurchasesNotReady` before migration 050. */
  current(userId: string, now: Date, sandbox: boolean): Promise<CurrentSubscription | null>;
}

/** Migration 050 has not been applied, so nobody can have paid and nobody may be asked to. */
export class PurchasesNotReady extends Error {}

/** The function or table is not there. */
const NOT_APPLIED = new Set(['42883', '42P01', 'PGRST202']);

export function supabaseEntitlementStore(db: AccessRpcClient): EntitlementStore {
  return {
    async apply(userId, sub, renewal) {
      const r = await db.rpc('subscription_apply', {
        p_user: userId, p_original_id: sub.originalTransactionId, p_environment: sub.environment, p_product: sub.productId,
        p_in_trial: sub.inTrial, p_purchased: sub.purchasedAt.toISOString(), p_expires: sub.expiresAt.toISOString(), p_revoked: sub.revokedAt?.toISOString() ?? null,
        p_signed: sub.signedAt.toISOString(), p_renews: renewal?.willRenew ?? null, p_grace: renewal?.graceUntil?.toISOString() ?? null,
        p_token: sub.accountToken,
      });
      if (r.error) throw new Error(`subscription_apply failed (${r.error.code ?? 'unknown'})`);
      return r.data as ApplyOutcome;
    },
    async current(userId, now, sandbox) {
      const r = await db.rpc('subscription_current', { p_user: userId, p_now: now.toISOString(), p_sandbox: sandbox });
      if (r.error) {
        if (NOT_APPLIED.has(r.error.code ?? '')) throw new PurchasesNotReady('migration 050 is not applied');
        throw new Error(`subscription_current failed (${r.error.code ?? 'unknown'})`);
      }
      return (r.data as CurrentSubscription | null) ?? null;
    },
  };
}
