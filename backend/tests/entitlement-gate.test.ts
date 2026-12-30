/** The paid doors (contract 01 §8): closed to people who have not paid, only while the paywall is on. */
import assert from 'node:assert/strict';
import test from 'node:test';
import { startHarness } from './support/harness.js';
import type { CurrentSubscription, EntitlementStore } from '../src/entitlement/store.js';

const USER = '11111111-1111-4111-8111-111111111111';
const NOW = Date.parse('2026-12-29T00:00:00.000Z');
const PAID: CurrentSubscription = { active: true, productId: 'retro.yearly', inTrial: false, expiresAt: '2027-12-29T00:00:00.000Z', willRenew: true, environment: 'production' };
const holding = (current: EntitlementStore['current']): EntitlementStore => ({ apply: async () => 'applied', current });

/** An empty body is refused as invalid_request once past the gate, so nothing is ever sent to the agent. */
async function codes(paywallRequired: boolean, entitlement: EntitlementStore, paths: [string, string][]) {
  const h = await startHarness({ now: NOW, entitlement, paywallRequired });
  try {
    const out: string[] = [];
    for (const [method, path] of paths) {
      const r = await h.request(method, path, method === 'GET' ? undefined : {}, { Authorization: `Bearer ${h.asUser(USER)}` });
      out.push((r.body as { error?: { code: string } }).error?.code ?? `ok ${r.status}`);
    }
    return out;
  } finally {
    await h.close();
  }
}

test('talking to retro needs a subscription only while the paywall is on; the first run never does', async () => {
  const talk: [string, string] = ['POST', '/v2/conversation'];
  const firstRun: [string, string] = ['POST', '/v2/voice/speak'];
  const none = holding(async () => null);
  const lapsed = holding(async () => ({ ...PAID, active: false }));
  assert.deepEqual(await codes(true, none, [talk, firstRun, ['GET', '/v2/entitlement']]), ['subscription_required', 'invalid_request', 'ok 200']);
  assert.deepEqual(await codes(true, lapsed, [talk]), ['subscription_required']);
  assert.deepEqual(await codes(true, holding(async () => PAID), [talk]), ['invalid_request']);
  assert.deepEqual(await codes(false, none, [talk]), ['invalid_request']);
});

test('when we cannot look it up, nobody who pays is locked out', async () => {
  assert.deepEqual(await codes(true, holding(() => Promise.reject(new Error('down'))), [['POST', '/v2/conversation']]), ['invalid_request']);
});
