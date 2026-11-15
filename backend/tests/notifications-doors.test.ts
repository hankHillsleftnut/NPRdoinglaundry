/**
 * Change 52 (F157): the off switch (contract 07 §5.4), against a real Postgres
 * (PGlite, migration 043). The door suite runs on both doors; the rest proves
 * a new person reads everything on, a PUT changes only what it names, one
 * person's switch is never another's, and registering a phone remembers its zone.
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test, { before } from 'node:test';
import { asServiceRole, freshDatabase, insertUser, type PGlite } from './support/database.js';
import { pgliteRpc } from './support/pglite-rpc.js';
import { pgliteOnboarding } from './support/pglite-onboarding.js';
import { doorSuite } from './support/door-suite.js';
import { startHarness, type Harness } from './support/harness.js';
import { userLookupWith, type UserRowsClient } from '../src/middleware/auth.js';
import { supabaseNotificationPreferenceStore, type NotificationPreferenceStore } from '../src/notifications/store.js';
import { supabaseDeviceStore, type DeviceStore } from '../src/devices/store.js';

const FIXTURES = join(__dirname, '..', '..', 'docs', 'team', 'contracts', 'fixtures', '07');
const fixture = (name: string) => JSON.parse(readFileSync(join(FIXTURES, name), 'utf8'));
const USER = '11111111-1111-4111-8111-111111111111';
const T0 = Date.parse('2026-11-14T22:00:00.000Z');
const ALL_ON = { briefReady: true, episodeReady: true, questions: true, checkIns: true, quietHours: { start: '21:00', end: '08:00' } };

let db: PGlite;
let notificationPreferences: NotificationPreferenceStore;
let devices: DeviceStore;
function asService<T extends object>(store: T): T {
  return Object.fromEntries(Object.entries(store).map(([k, fn]) => [k, (...a: unknown[]) => asServiceRole(db, () => (fn as (...x: unknown[]) => Promise<unknown>)(...a))])) as T;
}
before(async () => {
  db = await freshDatabase();
  notificationPreferences = asService(supabaseNotificationPreferenceStore(pgliteRpc(db)));
  devices = asService(supabaseDeviceStore(pgliteRpc(db)));
  await db.query(`INSERT INTO users (id, apple_user_id, access) VALUES ($1, $2, 'member')`, [USER, `apple-${USER}`]);
});
const stores = () => ({ notificationPreferences });

doorSuite({ method: 'GET', path: '/v2/notifications/preferences', bucket: 'read', invalid: { query: 'userId=someone' }, expect: () => ALL_ON, stores, now: T0 });
doorSuite({
  method: 'PUT', path: '/v2/notifications/preferences', bucket: 'write',
  validBody: { checkIns: true },
  invalid: { body: { episodeReady: 'no' } },
  expect: () => ALL_ON,
  stores, now: T0,
});

const harness = (): Promise<Harness> => startHarness({ now: T0, notificationPreferences, devices, userLookup: userLookupWith(pgliteOnboarding(db) as unknown as UserRowsClient) });
async function person(): Promise<string> {
  const id = await insertUser(db);
  await db.query(`UPDATE users SET access = 'member' WHERE id = $1`, [id]);
  return id;
}
const auth = (h: Harness, u: string, extra: Record<string, string> = {}) => ({ Authorization: `Bearer ${h.asUser(u)}`, ...extra });

test('a PUT changes only what it names, answers the contract\'s shape, and is one person\'s only', async () => {
  const h = await harness();
  try {
    const a = await person();
    const b = await person();
    const put = await h.request('PUT', '/v2/notifications/preferences', fixture('notifications.preferences.put.request.json'), auth(h, a));
    assert.equal(put.status, 200);
    assert.deepEqual(put.body, fixture('notifications.preferences.json'));
    await h.request('PUT', '/v2/notifications/preferences', { episodeReady: false }, auth(h, a));
    const mine = await h.request('GET', '/v2/notifications/preferences', undefined, auth(h, a));
    assert.deepEqual((mine.body as { data: unknown }).data, { ...ALL_ON, questions: false, episodeReady: false });
    const theirs = await h.request('GET', '/v2/notifications/preferences', undefined, auth(h, b));
    assert.deepEqual((theirs.body as { data: unknown }).data, ALL_ON);
    for (const bad of [{}, { quietHours: { start: '00:00', end: '00:00' } }, { episodeReady: false, userId: b }]) {
      assert.equal((await h.request('PUT', '/v2/notifications/preferences', bad, auth(h, a))).status, 400);
    }
  } finally { await h.close(); }
});

test('registering a phone remembers its zone for quiet hours; a zone nobody knows is not kept', async () => {
  const h = await harness();
  try {
    const a = await person();
    const body = { token: 'd'.repeat(64), environment: 'sandbox' };
    assert.equal((await h.request('POST', '/v2/devices', body, auth(h, a, { 'X-Time-Zone': 'Asia/Kolkata' }))).status, 200);
    assert.equal((await db.query<{ time_zone: string }>(`SELECT time_zone FROM users WHERE id = $1`, [a])).rows[0]!.time_zone, 'Asia/Kolkata');
    assert.equal((await h.request('POST', '/v2/devices', body, auth(h, a, { 'X-Time-Zone': 'Mars/Olympus' }))).status, 200);
    assert.equal((await h.request('POST', '/v2/devices', body, auth(h, a))).status, 200);
    assert.equal((await db.query<{ time_zone: string }>(`SELECT time_zone FROM users WHERE id = $1`, [a])).rows[0]!.time_zone, 'Asia/Kolkata');
    // L6: the database keeps only a zone the sender can use, even if a caller hands it another that Postgres knows
    for (const odd of ['EST5EDT', 'GMT', 'Mars/Olympus', '../etc']) await devices.rememberZone!(a, odd);
    assert.equal((await db.query<{ time_zone: string }>(`SELECT time_zone FROM users WHERE id = $1`, [a])).rows[0]!.time_zone, 'Asia/Kolkata');
  } finally { await h.close(); }
});

test('the tables are closed to everyone but the server', async () => {
  for (const role of ['anon', 'authenticated']) {
    await db.exec(`SET ROLE ${role}`);
    try {
      await assert.rejects(db.query('SELECT 1 FROM notification_log'), /permission denied/);
      await assert.rejects(db.query('SELECT 1 FROM notification_preferences'), /permission denied/);
      await assert.rejects(db.query(`SELECT push_due(now(), 1)`), /permission denied/);
    } finally { await db.exec('RESET ROLE'); }
  }
});
