import { Router, type Request, type Response } from 'express';
import rateLimit from 'express-rate-limit';
import { AutoRenewStatus, type SignedDataVerifier } from '@apple/app-store-server-library';
import type { EntitlementStore } from './store.js';
import { toSubscription, type AppStoreReader, type SignedSubscription, type Verified } from './verify.js';

/**
 * Apple's own messages about a subscription (App Store Server Notifications, version 2):
 *   POST /public/app-store/notifications { signedPayload }
 * A renewal, a cancellation, a refund, a failed card and its grace all reach us here, with the app closed.
 * No sign-in: Apple's signature is the proof, checked before anything is read. Apple tries again for days on
 * any answer but a 2xx, so a database failure answers 500 and nothing is lost.
 */
export interface AppleMessage {
  type: string;
  /** Null when the message is about no subscription of ours (Apple's test message, a price consent). */
  subscription: SignedSubscription | null;
  renewal: { willRenew: boolean; graceUntil: Date | null } | null;
}
export type MessageReader = (signedPayload: string) => Promise<Verified<AppleMessage>>;

export function appleMessageReader(read: AppStoreReader, productIds: readonly string[]): MessageReader {
  return (signedPayload) => read(async (verifier: SignedDataVerifier, environment) => {
    const message = await verifier.verifyAndDecodeNotification(signedPayload);
    const type = message.notificationType ?? 'unknown';
    const { signedTransactionInfo, signedRenewalInfo } = message.data ?? {};
    if (!signedTransactionInfo) return { type, subscription: null, renewal: null };
    const subscription = toSubscription(await verifier.verifyAndDecodeTransaction(signedTransactionInfo), environment, productIds);
    const info = signedRenewalInfo ? await verifier.verifyAndDecodeRenewalInfo(signedRenewalInfo) : null;
    return {
      type, subscription,
      renewal: info && { willRenew: info.autoRenewStatus === AutoRenewStatus.ON, graceUntil: info.gracePeriodExpiresDate ? new Date(info.gracePeriodExpiresDate) : null },
    };
  });
}

/** Per address. Far above what Apple sends us; a stranger's forged ones each cost a signature check, so there is an end to it. */
export const MESSAGES_A_MINUTE = 600;
const NAME = /^[A-Z_]{1,40}$/;

export function createAppStoreNotificationsRouter(deps: { read: MessageReader; store: EntitlementStore; reportBug: (err: unknown, where: string) => void }): Router {
  const router = Router();
  const limit = rateLimit({ windowMs: 60_000, max: MESSAGES_A_MINUTE, message: { received: false } });
  router.post('/public/app-store/notifications', limit, async (req: Request, res: Response) => {
    const signedPayload = (req.body as { signedPayload?: unknown } | undefined)?.signedPayload;
    if (typeof signedPayload !== 'string' || signedPayload.length < 20 || signedPayload.length > 100_000) {
      res.status(400).json({ received: false });
      return;
    }
    try {
      const message = await deps.read(signedPayload);
      if (!message.ok) {
        res.status(message.reason === 'invalid' ? 400 : 503).json({ received: false });
        return;
      }
      const { type, subscription, renewal } = message.value;
      const outcome = subscription ? await deps.store.apply(null, subscription, renewal) : 'nothing_to_do';
      // The kind and what came of it: never the purchase, never whose it is.
      console.log(`[app-store] ${NAME.test(type) ? type : 'unknown'} ${outcome}`);
      res.json({ received: true });
    } catch (err) {
      deps.reportBug(err, 'app-store.notifications');
      res.status(500).json({ received: false });
    }
  });
  return router;
}
