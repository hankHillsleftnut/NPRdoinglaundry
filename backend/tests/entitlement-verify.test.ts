/** What counts as "Apple signed this for us" (src/entitlement/verify.ts). Nothing here reaches the network. */
import assert from 'node:assert/strict';
import { generateKeyPairSync, X509Certificate } from 'node:crypto';
import test from 'node:test';
import { VerificationException, VerificationStatus } from '@apple/app-store-server-library';
import jwt from 'jsonwebtoken';
import { APPLE_ROOT_CA_G3 } from '../src/entitlement/apple-root.js';
import { paywallRequired } from '../src/utils/config.js';
import { createAppStoreReader, toSubscription, transactionVerifier } from '../src/entitlement/verify.js';

const settings = { bundleId: 'com.example.app', appAppleId: 123, productIds: ['retro.monthly', 'retro.yearly'], sandbox: true };
const EXPIRES = Date.parse('2027-01-28T00:00:00Z'), SIGNED = Date.parse('2026-12-29T00:00:00Z');
const payload = { originalTransactionId: '2000001', productId: 'retro.yearly', purchaseDate: SIGNED, expiresDate: EXPIRES, signedDate: SIGNED, bundleId: 'com.example.app', environment: 'Production' };

test('the certificate we trust is Apple\'s root, by its published fingerprint', () => {
  const cert = new X509Certificate(APPLE_ROOT_CA_G3);
  assert.equal(cert.fingerprint256, '63:34:3A:BF:B8:9A:6A:03:EB:B5:7E:9B:3F:5F:A7:BE:7C:4F:5C:75:6F:30:17:B3:A8:C4:88:C3:65:3E:91:79');
  assert.match(cert.subject, /Apple Root CA - G3/);
});

test('a purchase nobody at Apple signed is refused, however well made', async () => {
  const verify = transactionVerifier(settings);
  const { privateKey } = generateKeyPairSync('ec', { namedCurve: 'P-256' });
  const root = APPLE_ROOT_CA_G3.toString('base64');
  const forged = [
    'not.a.jws', '', 'x'.repeat(5000),
    // Signed with their own key, carrying Apple's real certificate as if it were theirs.
    jwt.sign(payload, privateKey, { algorithm: 'ES256', header: { alg: 'ES256', x5c: [root, root, root] } as never }),
    jwt.sign(payload, privateKey, { algorithm: 'ES256' }),
    // "alg: none", and the local-testing environments Apple's library accepts unsigned.
    jwt.sign({ ...payload, environment: 'Xcode' }, '', { algorithm: 'none' }),
    jwt.sign({ ...payload, environment: 'LocalTesting' }, '', { algorithm: 'none' }),
  ];
  for (const jws of forged) assert.deepEqual(await verify(jws), { ok: false, reason: 'invalid' }, jws.slice(0, 40));
});

test('only our own subscriptions count, and an account id that is not one is dropped', () => {
  const read = (over: object) => toSubscription({ ...payload, ...over }, 'production', settings.productIds);
  assert.equal(read({})?.expiresAt.getTime(), EXPIRES);
  assert.equal(read({})?.inTrial, false);
  assert.equal(read({ offerDiscountType: 'FREE_TRIAL' })?.inTrial, true);
  assert.equal(read({ appAccountToken: 'ABCDEF00-1111-4111-8111-111111111111' })?.accountToken, 'abcdef00-1111-4111-8111-111111111111');
  assert.equal(read({ appAccountToken: 'someone' })?.accountToken, null);
  assert.equal(read({ revocationDate: SIGNED })?.revokedAt?.getTime(), SIGNED);
  assert.equal(read({ isUpgraded: true })?.revokedAt?.getTime(), SIGNED, 'replaced by a newer purchase');
  for (const missing of [{ purchaseDate: undefined }, { productId: 'someone.elses' }, { expiresDate: undefined }, { signedDate: undefined }, { originalTransactionId: undefined }]) assert.equal(read(missing), null);
});

test('the paywall stays off when real purchases could not be checked', () => {
  const warned: string[] = [];
  const on = (env: Record<string, string>) => paywallRequired(env, (l) => warned.push(l));
  assert.equal(on({}), false);
  assert.equal(on({ PAYWALL_ENABLED: 'true', INVITE_APP_STORE_ID: '6400000000' }), true);
  assert.equal(warned.length, 0);
  assert.equal(on({ PAYWALL_ENABLED: 'true' }), false);
  assert.equal(warned.length, 1);
});

test('the right environment answers; Apple being unreachable is not "invalid"', async () => {
  const reader = createAppStoreReader(settings);
  const refuse = (status: VerificationStatus) => { throw new VerificationException(status); };
  const only = (name: string, other: VerificationStatus) => reader(async (_v, env) => (env === name ? env : refuse(other)));
  assert.deepEqual(await only('sandbox', VerificationStatus.INVALID_ENVIRONMENT), { ok: true, value: 'sandbox' });
  assert.deepEqual(await only('nobody', VerificationStatus.INVALID_ENVIRONMENT), { ok: false, reason: 'invalid' });
  assert.deepEqual(await only('nobody', VerificationStatus.RETRYABLE_VERIFICATION_FAILURE), { ok: false, reason: 'unavailable' });
  assert.deepEqual(await reader(async () => null), { ok: false, reason: 'invalid' });
  const production = createAppStoreReader({ ...settings, sandbox: false });
  assert.deepEqual(await production(async (_v, env) => (env === 'sandbox' ? env : refuse(VerificationStatus.INVALID_ENVIRONMENT))), { ok: false, reason: 'invalid' });
});
