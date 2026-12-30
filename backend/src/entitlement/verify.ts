/**
 * Reading what Apple signed (paywall, 29 Dec). A purchase is believed only when Apple's signature on it checks
 * out, it is for this app, and it is one of our subscriptions. Apple's own library does the cryptography,
 * including whether the signing certificate has been revoked.
 */
import { Environment, SignedDataVerifier, VerificationException, VerificationStatus, type JWSTransactionDecodedPayload } from '@apple/app-store-server-library';
import { APPLE_ROOT_CA_G3 } from './apple-root.js';

/** One subscription, as Apple signed it. */
export interface SignedSubscription {
  originalTransactionId: string;
  /** The Retrospect account the app attached when buying; null for one bought outside the app (an offer code in the App Store). */
  accountToken: string | null;
  environment: 'production' | 'sandbox';
  productId: string;
  inTrial: boolean;
  /** When this period was bought or renewed: the newest one is the one that counts. */
  purchasedAt: Date;
  expiresAt: Date;
  revokedAt: Date | null;
  signedAt: Date;
}

/** `invalid`: not something Apple signed for us. `unavailable`: Apple's certificate check could not be reached; worth another try. */
export type Verified<T> = { ok: true; value: T } | { ok: false; reason: 'invalid' | 'unavailable' };

export interface AppStoreSettings {
  bundleId: string;
  /** The app's number in App Store Connect. Without it real purchases cannot be checked, only sandbox ones. */
  appAppleId: number | null;
  productIds: readonly string[];
  /**
   * Sandbox purchases count. App Review buys in the sandbox against the live server, and TestFlight always does,
   * so refusing them there gets the app rejected. Only Apple's reviewers and our own testers can make one.
   */
  sandbox: boolean;
}

export type TransactionVerifier = (signedTransaction: string) => Promise<Verified<SignedSubscription>>;

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Every field we rely on, or null when it is not one of our subscriptions. */
export function toSubscription(t: JWSTransactionDecodedPayload, environment: SignedSubscription['environment'], productIds: readonly string[]): SignedSubscription | null {
  if (!t.originalTransactionId || !t.productId || !t.purchaseDate || !t.expiresDate || !t.signedDate) return null;
  if (!productIds.includes(t.productId)) return null;
  return {
    originalTransactionId: t.originalTransactionId,
    accountToken: t.appAccountToken && UUID.test(t.appAccountToken) ? t.appAccountToken.toLowerCase() : null,
    environment,
    productId: t.productId,
    inTrial: t.offerDiscountType === 'FREE_TRIAL',
    purchasedAt: new Date(t.purchaseDate),
    expiresAt: new Date(t.expiresDate),
    // Upgraded: a newer purchase took its place, and Apple gave back what was left of it.
    revokedAt: t.revocationDate ? new Date(t.revocationDate) : t.isUpgraded ? new Date(t.signedDate) : null,
    signedAt: new Date(t.signedDate),
  };
}

/** Runs `read` against each environment allowed: a payload says which it is for, and the wrong verifier refuses it. */
export function createAppStoreReader(settings: AppStoreSettings) {
  const verifiers: { name: SignedSubscription['environment']; verifier: SignedDataVerifier }[] = [];
  if (settings.appAppleId !== null) {
    verifiers.push({ name: 'production', verifier: new SignedDataVerifier([APPLE_ROOT_CA_G3], true, Environment.PRODUCTION, settings.bundleId, settings.appAppleId) });
  }
  if (settings.sandbox) verifiers.push({ name: 'sandbox', verifier: new SignedDataVerifier([APPLE_ROOT_CA_G3], true, Environment.SANDBOX, settings.bundleId) });

  return async function read<T>(decode: (v: SignedDataVerifier, environment: SignedSubscription['environment']) => Promise<T | null>): Promise<Verified<T>> {
    let unavailable = false;
    for (const { name, verifier } of verifiers) {
      try {
        const value = await decode(verifier, name);
        return value === null ? { ok: false, reason: 'invalid' } : { ok: true, value };
      } catch (err) {
        if (err instanceof VerificationException && err.status === VerificationStatus.RETRYABLE_VERIFICATION_FAILURE) unavailable = true;
      }
    }
    return { ok: false, reason: unavailable ? 'unavailable' : 'invalid' };
  };
}
export type AppStoreReader = ReturnType<typeof createAppStoreReader>;

export function transactionVerifier(settings: AppStoreSettings, read: AppStoreReader = createAppStoreReader(settings)): TransactionVerifier {
  return (signed) => read(async (v, environment) => toSubscription(await v.verifyAndDecodeTransaction(signed), environment, settings.productIds));
}
