import type { Router } from 'express';
import { z } from 'zod';
import type { DoorFactory } from '../doors/door.js';
import { DoorError } from '../doors/errors.js';
import { PurchasesNotReady, type CurrentSubscription, type EntitlementStore } from './store.js';
import type { TransactionVerifier } from './verify.js';

/**
 * Has this person paid (contract 01 §8):
 *   GET  /v2/entitlement                          what is stored
 *   POST /v2/entitlement  { signedTransaction }    right after buying or restoring: the purchase as Apple signed it
 *
 * `required` is the server's switch (PAYWALL_ENABLED): off, the app shows no paywall whatever is stored.
 * The app never says "I paid": it hands over Apple's signed purchase, and the account is the token's. One
 * bought for another Retrospect account is refused (`link: "other_account"`) while that account exists, and unlocks
 * nothing here; the database decides (migration 050).
 */
export interface EntitlementDoorDeps {
  store: EntitlementStore;
  verify: TransactionVerifier;
  required: boolean;
  sandbox: boolean;
}

const None = z.object({}).strict();
/** Apple's signed transactions are about 3 to 6 KB. */
export const SignedTransactionBody = z.object({ signedTransaction: z.string().min(20).max(32_000) }).strict();

const Subscription = {
  productId: z.string(), inTrial: z.boolean(), expiresAt: z.string().datetime(), willRenew: z.boolean(), environment: z.enum(['production', 'sandbox']),
};
/** Inactive carries no detail: the app needs none, and "expired yesterday" is the App Store's to say. */
export const EntitlementResponse = z.discriminatedUnion('active', [
  z.object({ active: z.literal(true), required: z.boolean(), ...Subscription }).strict(),
  z.object({ active: z.literal(false), required: z.boolean() }).strict(),
]);
export const EntitlementLinkResponse = z.object({ link: z.enum(['linked', 'other_account']), entitlement: EntitlementResponse }).strict();

export function toEntitlement(current: CurrentSubscription | null, required: boolean): z.infer<typeof EntitlementResponse> {
  if (!current?.active) return { active: false, required };
  const { productId, inTrial, expiresAt, willRenew, environment } = current;
  return { active: true, required, productId, inTrial, expiresAt, willRenew, environment };
}

export function mountEntitlementDoors(router: Router, door: DoorFactory, deps: EntitlementDoorDeps): void {
  const current = async (userId: string, now: number) => toEntitlement(await deps.store.current(userId, new Date(now), deps.sandbox), deps.required);

  router.get('/entitlement', door({
    name: 'entitlement.get',
    bucket: 'read',
    request: None,
    // Before migration 050 there is no paywall, whatever the switch says: a purchase could not be kept.
    call: (ctx) => current(ctx.userId, ctx.now).catch((err: unknown) => {
      if (err instanceof PurchasesNotReady) return { active: false as const, required: false };
      throw err;
    }),
    map: (r) => r,
  }));

  router.post('/entitlement', door({
    name: 'entitlement.link',
    bucket: 'write',
    request: SignedTransactionBody,
    call: async (ctx, req) => {
      const signed = await deps.verify(req.signedTransaction);
      if (!signed.ok) throw new DoorError(signed.reason === 'invalid' ? 'invalid_request' : 'upstream_unavailable');
      const outcome = await deps.store.apply(ctx.userId, signed.value, null);
      return { link: outcome === 'other_account' ? 'other_account' as const : 'linked' as const, entitlement: await current(ctx.userId, ctx.now) };
    },
    map: (r) => r,
  }));
}
