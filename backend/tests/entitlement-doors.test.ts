/**
 * Who has paid, against a real Postgres (PGlite, migration 050). Apple's signature is checked in
 * entitlement-verify.test.ts; here the check is replaced, so each test says what Apple signed.
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test, { before } from 'node:test';
import { applyMigration, asServiceRole, freshDatabase, insertUser, type PGlite } from './support/database.js';
import { doorSuite } from './support/door-suite.js';
import { startHarness } from './support/harness.js';
import { pgliteRpc } from './support/pglite-rpc.js';
import { EntitlementLinkResponse, EntitlementResponse } from '../src/entitlement/doors.js';
import { PurchasesNotReady, supabaseEntitlementStore, type EntitlementStore } from '../src/entitlement/store.js';
import type { SignedSubscription, Verified } from '../src/entitlement/verify.js';

const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const T0 = Date.parse('2026-10-21T23:00:00.000Z');
const DAY = 86_400_000;
const day = (n: number) => new Date(T0 + n * DAY);

let db: PGlite;
let store: EntitlementStore;
const serviceStore = (on: PGlite): EntitlementStore => {
  const s = supabaseEntitlementStore(pgliteRpc(on));
  return { apply: (...a) => asServiceRole(on, () => s.apply(...a)), current: (...a) => asServiceRole(on, () => s.current(...a)) };
};
before(async () => {
  db = await freshDatabase();
  store = serviceStore(db);
  for (const id of [USER, OTHER]) await db.query(`INSERT INTO users (id, apple_user_id, access) VALUES ($1, $2, 'member')`, [id, `apple-${id}`]);
});

let seq = 0;
const signed = (over: Partial<SignedSubscription> = {}): SignedSubscription => ({
  originalTransactionId: `chain-${++seq}`, accountToken: null, environment: 'production', productId: 'retro.yearly',
  inTrial: false, purchasedAt: day(0), expiresAt: day(30), revokedAt: null, signedAt: day(0), ...over,
});
const live = (userId: string, now = day(1), sandbox = true) => store.current(userId, now, sandbox);

// ---- The doors ----

doorSuite({
  method: 'GET', path: '/v2/entitlement', bucket: 'read', invalid: { query: '?userId=x' },
  expect: () => ({ active: false, required: false }), stores: () => ({ entitlement: store }), now: T0,
});
const suiteSigned = 'suite-purchase-signed-by-apple';
doorSuite({
  method: 'POST', path: '/v2/entitlement', bucket: 'write',
  validBody: { signedTransaction: suiteSigned }, invalid: { body: { signedTransaction: suiteSigned, active: true } },
  expect: () => ({ link: 'linked', entitlement: { active: false, required: false } }),
  // Already over, so it links and unlocks nothing, whoever sends it.
  stores: () => ({ entitlement: { apply: async () => 'applied', current: async () => null }, verifyTransaction: async () => ({ ok: true, value: signed({ expiresAt: day(-1) }) }) }), now: T0,
});

test('the contract\'s fixtures are what the doors answer', () => {
  const dir = join(__dirname, '..', '..', 'docs', 'team', 'contracts', 'fixtures', '01');
  for (const name of ['active-trial', 'active-monthly', 'inactive']) {
    EntitlementResponse.parse((JSON.parse(readFileSync(join(dir, `entitlement.${name}.json`), 'utf8')) as { data: unknown }).data);
  }
});

test('buying unlocks the buyer; the same purchase unlocks nobody else', async () => {
  const purchases = new Map<string, Verified<SignedSubscription>>([
    ['bought-by-user-in-the-app', { ok: true, value: signed({ accountToken: USER, inTrial: true }) }],
    ['bought-with-an-offer-code', { ok: true, value: signed() }],
    ['apple-could-not-be-reached', { ok: false, reason: 'unavailable' }],
  ]);
  const h = await startHarness({ now: T0 + DAY, entitlement: store, paywallRequired: true, verifyTransaction: async (jws) => purchases.get(jws) ?? { ok: false, reason: 'invalid' } });
  try {
    const send = async (user: string, signedTransaction: string) => h.request('POST', '/v2/entitlement', { signedTransaction }, { Authorization: `Bearer ${h.asUser(user)}` });
    const data = (r: { body: unknown }) => EntitlementLinkResponse.parse((r.body as { data: unknown }).data);

    const stolen = data(await send(OTHER, 'bought-by-user-in-the-app'));
    assert.deepEqual(stolen, { link: 'other_account', entitlement: { active: false, required: true } });
    assert.equal(await live(OTHER), null, 'nothing stored for them');

    const mine = data(await send(USER, 'bought-by-user-in-the-app'));
    assert.equal(mine.link, 'linked');
    assert.deepEqual(mine.entitlement, {
      active: true, required: true, productId: 'retro.yearly', inTrial: true, expiresAt: day(30).toISOString(), willRenew: true, environment: 'production',
    });

    // With no account on it, whoever sends it first holds it.
    assert.equal(data(await send(OTHER, 'bought-with-an-offer-code')).entitlement.active, true);
    assert.equal(data(await send(USER, 'bought-with-an-offer-code')).link, 'other_account');

    const forged = await send(USER, 'made-up-by-someone-clever');
    assert.equal(forged.status, 400);
    assert.equal((await send(USER, 'apple-could-not-be-reached')).status, 502);
    assert.ok(h.logLines.every((l) => !l.includes('bought-') && !l.includes('chain-')), 'no purchase in the log');
  } finally {
    await h.close();
  }
});

// ---- What is stored ----

test('late and repeated answers change nothing; a renewal, a refund and its reversal do', async () => {
  const user = await insertUser(db);
  const first = signed({ inTrial: true });
  assert.equal(await store.apply(user, first, null), 'applied');
  assert.equal(await store.apply(user, first, null), 'applied', 'the same again');

  const renewed = { ...first, inTrial: false, purchasedAt: day(30), expiresAt: day(60), signedAt: day(30) };
  assert.equal(await store.apply(null, renewed, { willRenew: true, graceUntil: null }), 'applied', 'Apple\'s own message needs no account');
  assert.equal(await store.apply(user, first, null), 'stale', 'the phone\'s old copy');
  assert.equal(await store.apply(user, { ...first, signedAt: day(40) }, null), 'stale', 'an old period signed again later');
  assert.equal((await live(user, day(45)))?.active, true);
  assert.equal((await live(user, day(45)))?.inTrial, false);

  assert.equal(await store.apply(null, { ...renewed, signedAt: day(46) }, { willRenew: false, graceUntil: null }), 'applied');
  assert.equal((await live(user, day(47)))?.willRenew, false, 'cancelled: still paid up');
  assert.equal((await live(user, day(47)))?.active, true);

  await store.apply(null, { ...renewed, signedAt: day(48), revokedAt: day(48) }, null);
  assert.equal((await live(user, day(49)))?.active, false, 'refunded');
  assert.equal(await store.apply(user, renewed, null), 'stale', 'the copy from before the refund does not bring it back');
  await store.apply(null, { ...renewed, signedAt: day(50) }, null);
  assert.equal((await live(user, day(51)))?.active, true, 'the refund was reversed');
});

test('a failed card keeps working through Apple\'s grace, then stops', async () => {
  const user = await insertUser(db);
  const sub = signed({ expiresAt: day(30) });
  await store.apply(user, sub, null);
  assert.equal((await live(user, day(31)))?.active, false);
  await store.apply(null, { ...sub, signedAt: day(30) }, { willRenew: true, graceUntil: day(46) });
  assert.equal((await live(user, day(40)))?.active, true);
  assert.equal((await live(user, day(47)))?.active, false);
  await store.apply(null, { ...sub, signedAt: day(41), purchasedAt: day(41), expiresAt: day(60) }, { willRenew: true, graceUntil: null });
  assert.equal((await live(user, day(50)))?.active, true, 'the card went through');
  assert.equal((await live(user, day(61)))?.active, false, 'the old grace is gone');
});

test('two subscriptions: the live one answers; sandbox counts only when allowed', async () => {
  const user = await insertUser(db);
  await store.apply(user, signed({ expiresAt: day(90), revokedAt: day(1), productId: 'retro.yearly' }), null);
  await store.apply(user, signed({ expiresAt: day(30), productId: 'retro.monthly', environment: 'sandbox' }), null);
  assert.deepEqual([(await live(user))?.productId, (await live(user))?.active], ['retro.monthly', true]);
  assert.equal((await live(user, day(1), false))?.active, false);
});

test('a deleted account takes its row with it, and a late message about it is nobody\'s', async () => {
  const user = await insertUser(db);
  const sub = signed({ accountToken: user });
  await store.apply(user, sub, null);
  await db.query('DELETE FROM users WHERE id = $1', [user]);
  assert.equal((await db.query('SELECT 1 FROM app_store_subscriptions WHERE original_transaction_id = $1', [sub.originalTransactionId])).rows.length, 0);
  assert.equal(await store.apply(null, sub, null), 'no_account');
  assert.equal(await store.apply(user, sub, null), 'no_account', 'its id on the purchase finds nobody');
});

test('refunded for a year, then a month bought: the month counts', async () => {
  const user = await insertUser(db);
  const year = signed({ expiresAt: day(365) });
  await store.apply(user, year, null);
  await store.apply(null, { ...year, signedAt: day(5), revokedAt: day(5) }, null);
  const month = { ...year, productId: 'retro.monthly', purchasedAt: day(6), signedAt: day(6), expiresAt: day(36) };
  assert.equal(await store.apply(user, month, null), 'applied');
  assert.deepEqual([(await live(user, day(7)))?.active, (await live(user, day(7)))?.productId], [true, 'retro.monthly']);
  assert.equal(await store.apply(user, { ...year, signedAt: day(8) }, null), 'stale', 'the year does not come back');
});

test('account deleted, still paying: the new account can take the subscription, and only one can', async () => {
  const old = await insertUser(db);
  const sub = signed({ accountToken: old });
  await store.apply(old, sub, null);
  const [mine, other] = [await insertUser(db), await insertUser(db)];
  assert.equal(await store.apply(mine, sub, null), 'other_account', 'while the old account exists it is theirs');
  await db.query('DELETE FROM users WHERE id = $1', [old]);
  assert.equal(await store.apply(mine, sub, null), 'applied');
  assert.equal((await live(mine))?.active, true);
  assert.equal(await store.apply(other, sub, null), 'other_account');
  assert.equal(await store.apply(null, { ...sub, purchasedAt: day(30), signedAt: day(30), expiresAt: day(60) }, null), 'applied', 'Apple still names the old account; it goes to who holds it');
  assert.equal((await live(mine, day(45)))?.active, true);
});

test('Apple\'s message can arrive before the phone\'s: it goes to the account named on the purchase', async () => {
  const user = await insertUser(db);
  assert.equal(await store.apply(null, signed(), null), 'no_account', 'no name on it: wait for the phone');
  assert.equal(await store.apply(null, signed({ accountToken: user }), { willRenew: true, graceUntil: null }), 'applied');
  assert.equal((await live(user))?.active, true);
});

test('one Apple Account, two Retrospect accounts: the newest purchase unlocks the account it was made from', async () => {
  for (const first of ['the phone', 'Apple'] as const) {
    const [a, c] = [await insertUser(db), await insertUser(db)];
    const old = signed({ accountToken: a });
    await store.apply(a, old, null);
    const again = { ...old, accountToken: c, purchasedAt: day(40), signedAt: day(40), expiresAt: day(70) };
    assert.equal(await store.apply(first === 'Apple' ? null : c, again, null), 'applied', first);
    assert.equal(await store.apply(first === 'Apple' ? c : null, again, null), 'applied');
    assert.equal((await live(c, day(41)))?.active, true);
    assert.equal(await live(a, day(41)), null, 'nothing left on the first');
    assert.equal(await store.apply(a, old, null), 'other_account', 'the old copy takes nothing back');
    assert.equal((await live(c, day(41)))?.active, true);
  }
});

test('Apple\'s late message about grace or a cancellation still counts after the phone\'s newer copy', async () => {
  const user = await insertUser(db);
  const sub = signed();
  await store.apply(user, sub, null);
  await store.apply(user, { ...sub, signedAt: day(30.02) }, null);
  assert.equal(await store.apply(null, { ...sub, signedAt: day(30.01) }, { willRenew: true, graceUntil: day(46) }), 'applied');
  assert.equal((await live(user, day(35)))?.active, true);
  assert.equal(await store.apply(null, { ...sub, signedAt: day(29) }, { willRenew: false, graceUntil: null }), 'stale', 'an older message does not undo it');
  await store.apply(user, { ...sub, signedAt: day(31) }, null);
  assert.equal((await live(user, day(35)))?.active, true, 'nor does the phone, which knows nothing of grace');
});

test('the same id in the sandbox and for real are two subscriptions', async () => {
  const user = await insertUser(db);
  const test = signed({ environment: 'sandbox' });
  await store.apply(user, test, null);
  await store.apply(user, { ...test, environment: 'production', signedAt: day(1), purchasedAt: day(1) }, null);
  assert.equal((await live(user, day(2), false))?.active, true);
});

test('before 050 is applied nobody is asked to pay and nothing breaks; applying it twice is fine', async () => {
  const old = await freshDatabase({ before: '050' });
  await assert.rejects(serviceStore(old).current(USER, day(0), true), PurchasesNotReady);
  const h = await startHarness({ now: T0, entitlement: serviceStore(old), paywallRequired: true });
  try {
    const headers = { Authorization: `Bearer ${h.asUser(USER)}` };
    assert.deepEqual((await h.request('GET', '/v2/entitlement', undefined, headers)).body, { success: true, data: { active: false, required: false } });
    const talk = await h.request('POST', '/v2/conversation', {}, headers);
    assert.equal((talk.body as { error: { code: string } }).error.code, 'invalid_request', 'not subscription_required');
  } finally {
    await h.close();
  }
  await applyMigration(old, '050_app_store_subscriptions.sql');
  await applyMigration(old, '050_app_store_subscriptions.sql');
  assert.equal(await serviceStore(old).current(USER, day(0), true), null);
});
