/** Apple's own messages (src/entitlement/notifications.ts), from the door to a real Postgres. */
import assert from 'node:assert/strict';
import test from 'node:test';
import { AutoRenewStatus, type SignedDataVerifier } from '@apple/app-store-server-library';
import { asServiceRole, freshDatabase, insertUser } from './support/database.js';
import { startHarness } from './support/harness.js';
import { pgliteRpc } from './support/pglite-rpc.js';
import { appleMessageReader, type MessageReader } from '../src/entitlement/notifications.js';
import { supabaseEntitlementStore, type EntitlementStore } from '../src/entitlement/store.js';
import type { AppStoreReader } from '../src/entitlement/verify.js';

const T0 = Date.parse('2026-12-29T00:00:00.000Z');
const DAY = 86_400_000;
const PATH = '/public/app-store/notifications';
const payload = (name: string) => ({ signedPayload: `signed-by-apple-for-us-${name}` });

/** What Apple's library would decode, by payload; anything else is not Apple's. */
function reader(messages: Record<string, { type: string; tx?: object; renewal?: object }>): MessageReader {
  let current: { type: string; tx?: object; renewal?: object } | undefined;
  const verifier = {
    verifyAndDecodeNotification: async (signed: string) => {
      current = messages[signed.replace('signed-by-apple-for-us-', '')];
      if (!current) throw new Error('not Apple');
      return { notificationType: current.type, data: current.tx ? { signedTransactionInfo: 'tx', ...(current.renewal ? { signedRenewalInfo: 'renewal' } : {}) } : undefined };
    },
    verifyAndDecodeTransaction: async () => current!.tx,
    verifyAndDecodeRenewalInfo: async () => current!.renewal,
  } as unknown as SignedDataVerifier;
  const read: AppStoreReader = async (decode) => {
    try {
      const value = await decode(verifier, 'production');
      return value === null ? { ok: false, reason: 'invalid' } : { ok: true, value };
    } catch {
      return { ok: false, reason: 'invalid' };
    }
  };
  return appleMessageReader(read, ['retro.monthly', 'retro.yearly']);
}

test('a renewal, a cancellation, a failed card and a refund each reach the account with the app closed', async () => {
  const db = await freshDatabase();
  const inner = supabaseEntitlementStore(pgliteRpc(db));
  const store: EntitlementStore = { apply: (...a) => asServiceRole(db, () => inner.apply(...a)), current: (...a) => asServiceRole(db, () => inner.current(...a)) };
  const user = await insertUser(db);
  const at = (d: number) => T0 + d * DAY;
  const tx = (bought: number, signed: number, over: object = {}) => ({
    originalTransactionId: 'chain-1', productId: 'retro.monthly', appAccountToken: user, purchaseDate: at(bought), expiresDate: at(bought + 30), signedDate: at(signed), ...over,
  });
  const on = { autoRenewStatus: AutoRenewStatus.ON };
  const h = await startHarness({
    now: T0, entitlement: store,
    readAppleMessage: reader({
      bought: { type: 'SUBSCRIBED', tx: tx(0, 0), renewal: on },
      renewed: { type: 'DID_RENEW', tx: tx(30, 30), renewal: on },
      cancelled: { type: 'DID_CHANGE_RENEWAL_STATUS', tx: tx(30, 35), renewal: { autoRenewStatus: AutoRenewStatus.OFF } },
      grace: { type: 'DID_FAIL_TO_RENEW', tx: tx(30, 60), renewal: { ...on, gracePeriodExpiresDate: at(76) } },
      refunded: { type: 'REFUND', tx: tx(30, 62, { revocationDate: at(62) }) },
      test: { type: 'TEST' },
      others: { type: 'SUBSCRIBED', tx: tx(0, 0, { productId: 'someone.elses' }) },
    }),
  });
  const send = async (name: string) => (await h.request('POST', PATH, payload(name))).status;
  const active = async (d: number) => (await store.current(user, new Date(at(d)), true))?.active ?? null;
  try {
    assert.equal(await send('bought'), 200);
    assert.equal(await active(10), true);
    assert.equal(await active(40), false);
    assert.equal(await send('renewed'), 200);
    assert.equal(await active(40), true);
    assert.equal(await send('cancelled'), 200);
    assert.equal((await store.current(user, new Date(at(40)), true))?.willRenew, false);
    assert.equal(await active(70), false);
    assert.equal(await send('grace'), 200);
    assert.equal(await active(70), true, 'Apple is still trying the card');
    assert.equal(await send('bought'), 200, 'an old message again');
    assert.equal(await active(70), true);
    assert.equal(await send('refunded'), 200);
    assert.equal(await active(63), false);

    assert.equal(await send('test'), 200);
    assert.equal(await send('others'), 200, 'nothing of ours: Apple need not send it again');
    assert.equal(await send('forged'), 400);
    assert.equal((await h.request('POST', PATH, {})).status, 400);
  } finally {
    await h.close();
    await db.close();
  }
});

test('Apple is asked to try again when we could not store it or could not check it; nothing private is logged', async () => {
  const down: EntitlementStore = { apply: () => Promise.reject(new Error('down')), current: async () => null };
  const tx = { originalTransactionId: 'chain-9', productId: 'retro.monthly', purchaseDate: T0, expiresDate: T0 + DAY, signedDate: T0 };
  const lines: string[] = [];
  const was = console.log;
  console.log = (...a: unknown[]) => { lines.push(a.join(' ')); };
  try {
    const h = await startHarness({ now: T0, entitlement: down, readAppleMessage: reader({ a: { type: 'DID_RENEW', tx } }) });
    try { assert.equal((await h.request('POST', PATH, payload('a'))).status, 500); } finally { await h.close(); }
    const h2 = await startHarness({ now: T0, entitlement: down, readAppleMessage: async () => ({ ok: false, reason: 'unavailable' }) });
    try { assert.equal((await h2.request('POST', PATH, payload('a'))).status, 503); } finally { await h2.close(); }
    const h3 = await startHarness({ now: T0, entitlement: { ...down, apply: async () => 'no_account' }, readAppleMessage: reader({ a: { type: 'DID_RENEW', tx } }) });
    try { assert.equal((await h3.request('POST', PATH, payload('a'))).status, 200); } finally { await h3.close(); }
  } finally {
    console.log = was;
  }
  assert.ok(lines.includes('[app-store] DID_RENEW no_account'));
  assert.ok(!lines.join('\n').includes('chain-9'));
});
