import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { Router } from 'express';
import test, { before, after } from 'node:test';
import { supabaseAccountSummary } from '../src/account/summary.js';
import { supabaseDeletionStore } from '../src/account/store.js';
import type { AccountDeletion } from '../src/account/deletion.js';
import { mountAccountDoors } from '../src/account/doors.js';
import { freshDatabase, type PGlite } from './support/database.js';
import { pgliteRpc } from './support/pglite-rpc.js';
import { doorSuite } from './support/door-suite.js';
import { startHarness } from './support/harness.js';

const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const SINCE = '2026-10-01T09:00:00.000Z';
const fixture = () => JSON.parse(readFileSync(join(__dirname, '../../docs/team/contracts/fixtures/06/account.apple.json'), 'utf8')) as { data: unknown };
const deletion: AccountDeletion = {
  request: async () => { throw new Error('summary must never request deletion'); },
  start: () => undefined,
  runNow: async () => 'busy',
  sweep: async () => 0,
};
let db: PGlite;
before(async () => {
  db = await freshDatabase();
  await db.query(`INSERT INTO users (id, apple_user_id, created_at, daily_brief_enabled) VALUES
    ($1, 'summary-test-user', $3, true), ($2, 'summary-test-other', NULL, false)`, [USER, OTHER, SINCE]);
});
after(async () => { await db?.close(); });
const summary = (enabled = false) => supabaseAccountSummary(pgliteRpc(db), { appleRevokeEnabled: enabled });

async function get(userId = USER, enabled = false) {
  const h = await startHarness({ account: deletion, accountSummary: summary(enabled) });
  try {
    const res = await h.request('GET', '/v2/account', undefined, { Authorization: `Bearer ${h.asUser(userId)}` });
    assert.equal(h.agentCalls.length, 0);
    assert.equal(h.logLines.some((line) => line.includes(SINCE) || line.includes('summary-test')), false);
    return res;
  } finally { await h.close(); }
}

test('GET /v2/account equals the Apple contract fixture', async () => {
  const res = await get();
  assert.equal(res.status, 200);
  assert.deepEqual((res.body as { data: unknown }).data, fixture().data);
});

test('the real summary store matches the fixture and writes nothing', async () => {
  const before = (await db.query('SELECT id, access, token_version FROM users ORDER BY id')).rows;
  assert.deepEqual(await summary().read(USER), fixture().data);
  assert.deepEqual((await db.query('SELECT id, access, token_version FROM users ORDER BY id')).rows, before);
  assert.equal((await db.query<{ n: number }>('SELECT count(*)::int AS n FROM account_deletions')).rows[0]!.n, 0);
});

test('Apple confirmation requires revoke enabled and no kept token', async () => {
  for (const kept of [false, true]) {
    await db.query('UPDATE users SET apple_refresh_token_ciphertext = $1 WHERE id = $2', [kept ? 'v1:test-sealed' : null, USER]);
    for (const enabled of [false, true]) {
      const res = await get(USER, enabled);
      assert.equal(res.status, 200);
      assert.equal((res.body as { data: { deletion: { needsAppleConfirmation: boolean } } }).data.deletion.needsAppleConfirmation, enabled && !kept);
    }
  }
  await db.query('UPDATE users SET apple_refresh_token_ciphertext = NULL WHERE id = $1', [USER]);
});

test('two users see only their own dates and brief switches, including a null date', async () => {
  assert.deepEqual((await get(OTHER)).body, { success: true, data: {
    signedInWith: 'apple', plan: null, memberSince: null, briefEnabled: false,
    deletion: { needsAppleConfirmation: false },
  } });
  assert.deepEqual((await get()).body, { success: true, data: fixture().data });
});

test('a missing users row is unauthenticated', async () => {
  const res = await get('33333333-3333-4333-8333-333333333333');
  assert.equal(res.status, 401);
  assert.equal((res.body as { error: { code: string } }).error.code, 'unauthenticated');
});

test('summary works without a deletion service dependency', async () => {
  const h = await startHarness({ accountSummary: summary() });
  try {
    const res = await h.request('GET', '/v2/account', undefined, { Authorization: `Bearer ${h.asUser(USER)}` });
    assert.equal(res.status, 200);
    assert.deepEqual((res.body as { data: unknown }).data, fixture().data);
  } finally { await h.close(); }
});

test('missing summary fails loudly as internal', async () => {
  const h = await startHarness({ v2Router: (door) => {
    const router = Router();
    mountAccountDoors(router, door, { deletion });
    return router;
  } });
  try {
    const res = await h.request('GET', '/v2/account', undefined, { Authorization: `Bearer ${h.asUser(USER)}` });
    assert.equal(res.status, 500);
    assert.equal((res.body as { error: { code: string } }).error.code, 'internal');
  } finally { await h.close(); }
});

doorSuite({
  method: 'GET', path: '/v2/account', bucket: 'read',
  openToWaitlisted: true, openToSuspended: true,
  invalid: { query: 'userId=someone-else' },
  stores: () => ({ accountSummary: summary() }),
  expect: () => fixture().data,
});

test('an already locked deletion never asks for Apple confirmation and reads write nothing', async () => {
  const locked = await supabaseDeletionStore(pgliteRpc(db)).lock(OTHER, SINCE, false, null);
  assert.equal(locked.outcome, 'locked');
  const before = (await db.query('SELECT id, access, token_version FROM users ORDER BY id')).rows;
  const result = await summary(true).read(OTHER);
  assert.equal(result.deletion.needsAppleConfirmation, false);
  assert.deepEqual((await db.query('SELECT id, access, token_version FROM users ORDER BY id')).rows, before);
});
