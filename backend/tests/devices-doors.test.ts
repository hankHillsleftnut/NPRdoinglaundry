/**
 * BE.devices: push tokens, against a real Postgres (PGlite, migration 030).
 * The door suite runs on both doors; the rest proves the rules that keep a
 * token with the person it belongs to: it moves, never copies; one person's
 * sign-out never touches another's; and the token is in no log line and no
 * error body.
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
import { supabaseDeviceStore, type DeviceStore } from '../src/devices/store.js';
import { DOOR_LOG_FIELDS } from '../src/utils/log.js';

const FIXTURES = join(__dirname, '..', '..', 'docs', 'team', 'contracts', 'fixtures', '01');
const request = JSON.parse(readFileSync(join(FIXTURES, 'device.register.request.json'), 'utf8')) as { token: string; environment: string; appVersion: string };
const MIGRATION = join(__dirname, '..', '..', 'supabase', 'migrations', '030_devices.sql');
const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const T0 = Date.parse('2026-10-21T23:00:00.000Z');
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

let db: PGlite;
let devices: DeviceStore;
function asService<T extends object>(store: T): T {
  return Object.fromEntries(Object.entries(store).map(([k, fn]) => [k, (...a: unknown[]) => asServiceRole(db, () => (fn as (...x: unknown[]) => Promise<unknown>)(...a))])) as T;
}
before(async () => {
  db = await freshDatabase();
  devices = asService(supabaseDeviceStore(pgliteRpc(db)));
  for (const id of [USER, OTHER]) await db.query(`INSERT INTO users (id, apple_user_id, access) VALUES ($1, $2, 'member')`, [id, `apple-${id}`]);
});

const stores = () => ({ devices });

doorSuite({
  method: 'POST', path: '/v2/devices', bucket: 'write',
  validBody: request,
  invalid: { body: { ...request, environment: 'staging' } },
  expect: () => ({}),
  stores, now: T0,
});

const PATH_TOKEN = '00000000000000000000000000000000000000000000000000000000000000aa';
doorSuite({
  method: 'DELETE', path: `/v2/devices/${PATH_TOKEN}`, bucket: 'write',
  invalid: { body: { userId: OTHER } },
  expect: () => ({}),
  stores, now: T0,
});

// ---- The rules, each on fresh people and fresh tokens ----

let seq = 0;
/** A distinct 64-hex token per test. */
const newToken = () => (++seq).toString(16).padStart(64, 'b');
const harness = (): Promise<Harness> => startHarness({ now: T0, devices, userLookup: userLookupWith(pgliteOnboarding(db) as unknown as UserRowsClient) });
async function person(): Promise<string> {
  const id = await insertUser(db);
  await db.query(`UPDATE users SET access = 'member' WHERE id = $1`, [id]);
  return id;
}
const auth = (h: Harness, u: string) => ({ Authorization: `Bearer ${h.asUser(u)}` });
const post = (h: Harness, u: string, body: unknown) => h.request('POST', '/v2/devices', body, auth(h, u));
const del = (h: Harness, u: string, token: string) => h.request('DELETE', `/v2/devices/${token}`, undefined, auth(h, u));
const code = (body: unknown) => (body as { error?: { code?: string } }).error?.code;
async function rows(token: string) {
  const { rows: r } = await db.query<{ user_id: string; environment: string; app_version: string | null; created_at: Date; last_seen_at: Date }>(
    `SELECT user_id, environment, app_version, created_at, last_seen_at FROM devices WHERE token = $1 ORDER BY environment`, [token],
  );
  return r;
}

test('migration 030 applies on a fresh database; the table has row-level security and the functions are service-role only', async () => {
  assert.match(readFileSync(MIGRATION, 'utf8').replace(/\n-- /g, ' '), /never applied to production by an agent/);
  const t = await db.query<{ relrowsecurity: boolean }>(`SELECT relrowsecurity FROM pg_class WHERE relname = 'devices'`);
  assert.equal(t.rows[0]?.relrowsecurity, true);
  const p = await db.query<{ n: number }>(`SELECT count(*)::int AS n FROM pg_policies WHERE tablename = 'devices'`);
  assert.equal(p.rows[0]!.n, 0, 'no policies: service role only');
  const g = await db.query<{ fn: string; anon: boolean; svc: boolean }>(
    `SELECT p.proname AS fn, has_function_privilege('anon', p.oid, 'EXECUTE') AS anon, has_function_privilege('service_role', p.oid, 'EXECUTE') AS svc
     FROM pg_proc p WHERE p.proname IN ('device_register', 'device_unregister') ORDER BY 1`,
  );
  assert.deepEqual(g.rows, [{ fn: 'device_register', anon: false, svc: true }, { fn: 'device_unregister', anon: false, svc: true }]);
  await db.exec(readFileSync(MIGRATION, 'utf8')); // idempotent
});

test('register twice is one row; created_at stays and last_seen_at moves', async () => {
  const h = await harness();
  try {
    const u = await person();
    const token = newToken();
    const body = { token, environment: 'sandbox', appVersion: '1.0 (42)' };
    assert.equal((await post(h, u, body)).status, 200);
    const first = (await rows(token))[0]!;
    await sleep(15);
    const again = await post(h, u, { ...body, appVersion: '1.1 (43)' });
    assert.equal(again.status, 200);
    assert.deepEqual(again.body, { success: true, data: {} });
    const r = await rows(token);
    assert.equal(r.length, 1);
    assert.equal(r[0]!.user_id, u);
    assert.equal(r[0]!.app_version, '1.1 (43)');
    assert.equal(r[0]!.created_at.getTime(), first.created_at.getTime());
    assert.ok(r[0]!.last_seen_at.getTime() > first.last_seen_at.getTime());
  } finally {
    await h.close();
  }
});

test('a second person registering the same token takes it: one row, theirs', async () => {
  const h = await harness();
  try {
    const a = await person();
    const b = await person();
    const token = newToken();
    assert.equal((await post(h, a, { token, environment: 'production' })).status, 200);
    assert.equal((await post(h, b, { token, environment: 'production' })).status, 200);
    const r = await rows(token);
    assert.equal(r.length, 1);
    assert.equal(r[0]!.user_id, b, 'the token moved; it is not held by both');
    // The earlier person's sign-out afterwards leaves the new holder's row alone.
    assert.equal((await del(h, a, token)).status, 200);
    assert.equal((await rows(token)).length, 1);
  } finally {
    await h.close();
  }
});

test('the same token in the other environment is a second row', async () => {
  const h = await harness();
  try {
    const u = await person();
    const token = newToken();
    await post(h, u, { token, environment: 'sandbox' });
    await post(h, u, { token, environment: 'production' });
    assert.deepEqual((await rows(token)).map((x) => x.environment), ['production', 'sandbox']);
    assert.equal((await del(h, u, token)).status, 200);
    assert.equal((await rows(token)).length, 0, 'sign-out removes both environments');
  } finally {
    await h.close();
  }
});

test("another person's DELETE leaves the row and still answers 200; an unknown token answers 200", async () => {
  const h = await harness();
  try {
    const a = await person();
    const b = await person();
    const token = newToken();
    await post(h, a, { token, environment: 'sandbox' });
    const foreign = await del(h, b, token);
    assert.equal(foreign.status, 200);
    assert.deepEqual(foreign.body, { success: true, data: {} });
    assert.equal((await rows(token))[0]!.user_id, a);
    const unknown = await del(h, b, newToken());
    assert.equal(unknown.status, 200);
    assert.deepEqual(unknown.body, { success: true, data: {} });
    // The owner's own sign-out takes it, and a second sign-out is still 200.
    assert.equal((await del(h, a, token)).status, 200);
    assert.equal((await rows(token)).length, 0);
    assert.equal((await del(h, a, token)).status, 200);
  } finally {
    await h.close();
  }
});

test('a bad token, a bad environment, a bad version or an extra field is invalid_request; nothing is stored', async () => {
  const h = await harness();
  try {
    const u = await person();
    const token = newToken();
    const bad: unknown[] = [
      { token: 'zz'.repeat(32), environment: 'sandbox' },
      { token: 'ab'.repeat(31), environment: 'sandbox' },
      { token: 'ab'.repeat(101), environment: 'sandbox' },
      { token, environment: 'staging' },
      { token },
      { token, environment: 'sandbox', appVersion: 'not a version' },
      { token, environment: 'sandbox', userId: OTHER },
    ];
    for (const body of bad) {
      const res = await post(h, u, body);
      assert.equal(res.status, 400, JSON.stringify(body));
      assert.equal(code(res.body), 'invalid_request');
    }
    for (const t of ['nothex', 'ab'.repeat(31), 'ab'.repeat(101)]) {
      const res = await del(h, u, t);
      assert.equal(res.status, 400, t);
      assert.equal(code(res.body), 'invalid_request');
    }
    assert.equal((await rows(token)).length, 0);
  } finally {
    await h.close();
  }
});

test('unauthenticated is unauthenticated on both doors', async () => {
  const h = await harness();
  try {
    const token = newToken();
    const p = await h.request('POST', '/v2/devices', { token, environment: 'sandbox' }, {});
    assert.equal(p.status, 401);
    assert.equal(code(p.body), 'unauthenticated');
    const d = await h.request('DELETE', `/v2/devices/${token}`, undefined, {});
    assert.equal(d.status, 401);
    assert.equal(code(d.body), 'unauthenticated');
    assert.equal((await rows(token)).length, 0);
  } finally {
    await h.close();
  }
});

test('every log key is one of the door kit\'s; the token and the app version appear in no log line and no error body', async () => {
  const h = await harness();
  try {
    const u = await person();
    const token = newToken();
    const version = '9.8.7 (654)';
    await post(h, u, { token, environment: 'sandbox', appVersion: version });
    await del(h, u, token);
    const failed = await post(h, u, { token, environment: 'staging', appVersion: version });
    const failedDelete = await del(h, u, token.slice(0, 10));
    for (const res of [failed, failedDelete]) {
      const text = JSON.stringify(res.body);
      assert.equal(text.includes(token), false);
      assert.equal(text.includes(version), false);
    }
    const lines = h.logLines.filter((l) => l.includes('devices.'));
    assert.ok(lines.length >= 4, 'each call logged');
    for (const line of lines) {
      const parsed = JSON.parse(line) as Record<string, unknown>;
      for (const key of Object.keys(parsed)) assert.ok((DOOR_LOG_FIELDS as readonly string[]).includes(key) || key === 'level' || key === 'time' || key === 'msg' || key === 'at', `unexpected log key ${key}`);
      assert.equal(line.includes(token), false, 'the token is never logged');
      assert.equal(line.includes(token.slice(0, 10)), false);
      assert.equal(line.includes(version), false, 'the body\'s app version is never logged');
    }
  } finally {
    await h.close();
  }
});

test('a database failure throws with the code only, never the token', async () => {
  const token = newToken();
  const store = supabaseDeviceStore({ rpc: async () => ({ data: null, error: { code: '23503' } }) });
  await assert.rejects(store.register(USER, { token, environment: 'sandbox', appVersion: null }), (e: Error) => e.message === 'device_register failed (23503)' && !e.message.includes(token));
  await assert.rejects(store.unregister(USER, token), (e: Error) => e.message === 'device_unregister failed (23503)');
});
