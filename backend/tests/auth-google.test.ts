import assert from 'node:assert/strict';
import test, { before, after } from 'node:test';
import type { Request, Response, Router } from 'express';
import type { AppDeps } from '../src/app.js';
import type { JWTVerifyGetKey, JWTPayload } from 'jose';
import { readFileSync } from 'node:fs';
import { createSessionRouter, AuthResponse, type SessionRouteDeps } from '../src/sessions/routes.js';
import { applyMigration, freshDatabase, type PGlite } from './support/database.js';
import { pgliteRpc } from './support/pglite-rpc.js';
import { supabaseSessionStore } from '../src/sessions/store.js';
import { hashNonce } from '../src/sessions/tokens.js';
import { MemoryLimiter } from '../src/doors/limits.js';
import { config } from '../src/utils/config.js';
import type { UsersClient } from '../src/services/users.js';
import { userLookupWith } from '../src/middleware/auth.js';
import { pgliteQuery } from './support/pglite-query.js';

let db: PGlite;
let jose: typeof import('jose');
let keys: JWTVerifyGetKey;
type Key = Awaited<ReturnType<typeof import('jose')['generateKeyPair']>>['privateKey'];
let privateKey: Key;
let otherKey: Key;
let originalIds: string[];
let sequence = 0;
const email = 'google-fixture@example.test';
const nonce = () => `google-nonce-${String(++sequence).padStart(16, '0')}`;

before(async () => {
  jose = await import('jose');
  const pair = await jose.generateKeyPair('RS256', { extractable: true });
  privateKey = pair.privateKey;
  keys = jose.createLocalJWKSet({ keys: [{ ...await jose.exportJWK(pair.publicKey), alg: 'RS256' }] });
  otherKey = (await jose.generateKeyPair('RS256')).privateKey;
  originalIds = [...config.google.signInClientIds];
  config.google.signInClientIds.splice(0, Infinity, 'google-ios-test', 'google-web-test');
  // Migration 045 (Google identity) is part of the numbered sequence now (B05).
  db = await freshDatabase();
});
after(async () => {
  config.google.signInClientIds.splice(0, Infinity, ...originalIds);
  await db?.close();
});

function token(raw: string, claims: JWTPayload = {}, key = privateKey) {
  return new jose.SignJWT({ sub: 'google-subject', iss: 'https://accounts.google.com', aud: 'google-ios-test',
    iat: Math.floor(Date.now() / 1000), exp: Math.floor(Date.now() / 1000) + 600,
    nonce: hashNonce(raw), email, email_verified: true, given_name: 'Sam', ...claims })
    .setProtectedHeader({ alg: 'RS256' }).sign(key);
}

// Exercise the router with Request/Response doubles; no sockets or remote keys.
function post(router: Router, path: string, body: unknown): Promise<{ status: number; body: any }> {
  return new Promise((resolve, reject) => {
    let status = 200;
    const res = { status(n: number) { status = n; return this; }, setHeader() {}, json(answer: unknown) { resolve({ status, body: answer }); } } as unknown as Response;
    router({ method: 'POST', url: path, body, ip: '127.0.0.1', headers: {} } as Request, res,
      (err?: unknown) => err ? reject(err) : resolve({ status: 404, body: {} }));
  });
}

// Real account code against Postgres, including unique violations during races.
function accountsDb(): UsersClient {
  const query = pgliteQuery(db);
  return { from(table) {
    return {
      select: (columns: string) => query.from(table).select(columns),
      insert(values: Record<string, unknown>) { return { select(columns: string) { return { async single() {
        try {
          const names = Object.keys(values);
          const { rows } = await db.query(`INSERT INTO users (${names.join(',')}) VALUES (${names.map((_, i) => `$${i + 1}`).join(',')}) RETURNING ${columns}`, Object.values(values));
          return { data: rows[0], error: null };
        } catch (err) { return { data: null, error: { code: (err as { code: string }).code, message: 'insert failed' } }; }
      } }; } }; },
      update() { throw new Error('sign-in must not update an existing profile'); },
    };
  } } as UsersClient;
}

async function harness(keySet: JWTVerifyGetKey = keys) {
  const { verifyGoogleSignIn } = await import('../src/services/google-auth.js');
  const { findOrCreateAppleAccount, findOrCreateGoogleAccount } = await import('../src/services/users.js');
  const lines: unknown[] = [];
  const bugs: unknown[] = [];
  const store = supabaseSessionStore(pgliteRpc(db));
  const users = userLookupWith(pgliteQuery(db));
  const router = createSessionRouter({ store, users, now: Date.now, secret: config.jwt.secret,
    limiter: new MemoryLimiter(), log: { door: (line) => lines.push(line) },
    auth: (_req, _res, next) => next(), reportBug: (err) => { bugs.push(err); },
    verifyApple: async () => { throw new Error('not Apple'); }, verifyGoogle: (value) => verifyGoogleSignIn(value, keySet),
    accounts: { findOrCreateApple: (sub, profile) => findOrCreateAppleAccount(accountsDb(), 'users', sub, profile),
      findOrCreateGoogle: (sub, profile) => findOrCreateGoogleAccount(accountsDb(), 'users', sub, profile) },
  });
  return { router, lines, bugs, users, store };
}

test('Google creates a Google-only row, replays fail, returning sign-ins reuse it, and refresh works', async () => {
  const h = await harness();
  const raw = nonce(), idToken = await token(raw);
  const first = await post(h.router, '/google', { idToken, rawNonce: raw });
  assert.equal(first.status, 200);
  const data = AuthResponse.parse(first.body.data);
  assert.equal(data.user.isNew, true);
  assert.equal(data.user.firstName, 'Sam');
  assert.equal(data.access.state, 'waitlisted');
  const { rows } = await db.query('SELECT apple_user_id, google_user_id FROM users WHERE id = $1', [data.user.id]);
  assert.deepEqual(rows, [{ apple_user_id: null, google_user_id: 'google-subject' }]);
  const replay = await post(h.router, '/google', { idToken, rawNonce: raw });
  assert.equal(replay.status, 401);
  assert.equal(replay.body.error.code, 'invalid_credentials');
  const nextRaw = nonce();
  const again = await post(h.router, '/google', { idToken: await token(nextRaw), rawNonce: nextRaw });
  assert.equal(again.body.data.user.id, data.user.id);
  assert.equal(again.body.data.user.isNew, false);
  const refresh = await post(h.router, '/refresh', { refreshToken: data.refreshToken });
  assert.equal(refresh.status, 200);
  AuthResponse.parse(refresh.body.data);
  for (const value of [raw, hashNonce(raw), idToken, email, data.accessToken, data.refreshToken]) {
    assert.equal(JSON.stringify(h.lines).includes(value), false, 'credentials must not reach logs');
  }
});

test('used Google credentials stay rejected after nonce cleanup while the token is unexpired', async (t) => {
  const now = Date.now();
  t.mock.timers.enable({ apis: ['Date'], now });
  const h = await harness();
  const raw = nonce();
  const idToken = await token(raw, { exp: Math.floor(now / 1000) + 3600 });
  assert.equal((await post(h.router, '/google', { idToken, rawNonce: raw })).status, 200);
  const before = await db.query('SELECT count(*) FROM refresh_tokens');
  t.mock.timers.tick(601_000);
  // Run the real cleanup and prove the spent nonce has actually been forgotten.
  await supabaseSessionStore(pgliteRpc(db)).useNonce(hashNonce(nonce()), new Date().toISOString());
  assert.deepEqual((await db.query('SELECT nonce_hash FROM auth_nonces WHERE nonce_hash = $1', [hashNonce(raw)])).rows, []);
  assert.ok(jose.decodeJwt(idToken).exp! > Math.floor(Date.now() / 1000));
  const replay = await post(h.router, '/google', { idToken, rawNonce: raw });
  assert.equal(replay.status, 401);
  assert.equal(replay.body.error.code, 'invalid_credentials');
  assert.deepEqual((await db.query('SELECT count(*) FROM refresh_tokens')).rows, before.rows);
});

test('Google accepts slight clock skew but refuses far-future credentials', async (t) => {
  const now = 1_800_000_000_000;
  t.mock.timers.enable({ apis: ['Date'], now });
  const h = await harness();
  for (const [ahead, status] of [[5, 200], [60, 401]] as const) {
    const raw = nonce();
    const idToken = await token(raw, { iat: now / 1000 + ahead });
    assert.equal((await post(h.router, '/google', { idToken, rawNonce: raw })).status, status);
  }
});

test('Google replay at 600.x seconds fails on token age alone, even after the nonce row is cleaned up', async (t) => {
  const now = 1_800_000_000_100;
  t.mock.timers.enable({ apis: ['Date'], now });
  const h = await harness();
  const raw = nonce();
  const idToken = await token(raw, { exp: Math.floor(now / 1000) + 3600 });
  assert.equal((await post(h.router, '/google', { idToken, rawNonce: raw })).status, 200);
  const before = (await db.query('SELECT count(*) FROM refresh_tokens')).rows;
  t.mock.timers.tick(599_000);
  const delayed = await harness(async (...args) => {
    const key = await keys(...args);
    t.mock.timers.tick(1_500);
    return key;
  });
  assert.equal((await post(delayed.router, '/google', { idToken, rawNonce: raw })).status, 401);
  await supabaseSessionStore(pgliteRpc(db)).useNonce(hashNonce(nonce()), new Date().toISOString());
  assert.deepEqual((await db.query('SELECT nonce_hash FROM auth_nonces WHERE nonce_hash = $1', [hashNonce(raw)])).rows, []);
  const replay = await post(h.router, '/google', { idToken, rawNonce: raw });
  assert.equal(replay.status, 401);
  assert.equal(replay.body.error.code, 'invalid_credentials');
  assert.deepEqual((await db.query('SELECT count(*) FROM refresh_tokens')).rows, before);
});

test('Google refuses a sign-in whose key verification outlives nonce retention', async (t) => {
  const now = 1_800_000_000_100;
  t.mock.timers.enable({ apis: ['Date'], now });
  const raw = nonce();
  // Even at the end of a long key fetch this credential has an acceptable iat.
  const idToken = await token(raw, { iat: Math.floor(now / 1000) + 601, exp: Math.floor(now / 1000) + 3600 });
  const h = await harness(async (...args) => {
    const key = await keys(...args);
    t.mock.timers.tick(601_000);
    return key;
  });
  const before = (await db.query('SELECT count(*) FROM refresh_tokens')).rows;
  const timeout = await post(h.router, '/google', { idToken, rawNonce: raw });
  assert.equal(timeout.status, 504);
  assert.equal(timeout.body.error.code, 'upstream_timeout');
  assert.deepEqual((await db.query('SELECT count(*) FROM refresh_tokens')).rows, before);
});

test('Google refuses a skewed credential after cleanup and a nonce operation delayed past retention', async (t) => {
  const now = 1_800_000_000_100;
  t.mock.timers.enable({ apis: ['Date'], now });
  const h = await harness();
  const raw = nonce();
  const idToken = await token(raw, { iat: Math.floor(now / 1000) + 5, exp: Math.floor(now / 1000) + 3600 });
  assert.equal((await post(h.router, '/google', { idToken, rawNonce: raw })).status, 200);
  const before = (await db.query('SELECT count(*) FROM refresh_tokens')).rows;
  const useNonce = h.store.useNonce;
  h.store.useNonce = async (...args) => {
    t.mock.timers.tick(600_500);
    await useNonce(hashNonce(nonce()), new Date().toISOString());
    return useNonce(...args);
  };
  // Verification succeeds before the await, but the nonce has gone by its return.
  const timeout = await post(h.router, '/google', { idToken, rawNonce: raw });
  assert.equal(timeout.status, 401);
  assert.equal(timeout.body.error.code, 'invalid_credentials');
  assert.equal((await post(h.router, '/google', { idToken, rawNonce: raw })).status, 401);
  assert.deepEqual((await db.query('SELECT count(*) FROM refresh_tokens')).rows, before);
});

for (const phase of ['keys', 'nonce'] as const) {
  test(`Google ${phase} latency respects the 15-second request budget`, async (t) => {
    t.mock.timers.enable({ apis: ['Date'], now: 1_800_000_000_100 });
    for (const duration of [14_999, 15_000, 15_001]) {
      const raw = nonce(), idToken = await token(raw);
      const h = await harness(phase === 'keys' ? async (...args) => {
        const key = await keys(...args);
        t.mock.timers.tick(duration);
        return key;
      } : keys);
      const useNonce = h.store.useNonce;
      let nonceCalls = 0;
      h.store.useNonce = async (...args) => {
        nonceCalls++;
        if (phase === 'nonce') t.mock.timers.tick(duration);
        return useNonce(...args);
      };
      const before = (await db.query<{ count: number }>('SELECT count(*) FROM refresh_tokens')).rows;
      const answer = await post(h.router, '/google', { idToken, rawNonce: raw });
      if (duration <= 15_000) {
        assert.equal(answer.status, 200);
        AuthResponse.parse(answer.body.data);
        assert.equal(Number((await db.query<{ count: number }>('SELECT count(*) FROM refresh_tokens')).rows[0]!.count), Number(before[0]!.count) + 1);
      } else {
        assert.equal(answer.status, phase === 'keys' ? 504 : 401);
        assert.equal(answer.body.error.code, phase === 'keys' ? 'upstream_timeout' : 'invalid_credentials');
        assert.equal(answer.body.error.message, phase === 'keys'
          ? 'that took too long. try again.' : "that didn't work. nothing is lost; try again.");
        assert.deepEqual((await db.query('SELECT count(*) FROM refresh_tokens')).rows, before);
      }
      assert.equal(nonceCalls, phase === 'keys' && duration > 15_000 ? 0 : 1);
      if (phase === 'nonce' && duration > 15_000) {
        assert.equal((await post(h.router, '/google', { idToken, rawNonce: raw })).status, 401);
        assert.deepEqual((await db.query('SELECT count(*) FROM refresh_tokens')).rows, before);
      }
    }
  });
}

test('Google JWKS timeout is retryable before spending the nonce and is not our bug', async () => {
  const h = await harness(async () => {
    throw Object.assign(new Error('timeout'), { code: 'ERR_JWKS_TIMEOUT' });
  });
  let nonceCalls = 0;
  const useNonce = h.store.useNonce;
  h.store.useNonce = async (...args) => { nonceCalls++; return useNonce(...args); };
  const raw = nonce(), idToken = await token(raw);
  const before = (await db.query('SELECT count(*) FROM refresh_tokens')).rows;
  const answer = await post(h.router, '/google', { idToken, rawNonce: raw });
  assert.equal(answer.status, 504);
  assert.equal(answer.body.error.code, 'upstream_timeout');
  assert.equal(nonceCalls, 0);
  assert.equal(h.bugs.length, 0);
  assert.deepEqual((await db.query('SELECT count(*) FROM refresh_tokens')).rows, before);
  const retry = await harness();
  assert.equal((await post(retry.router, '/google', { idToken, rawNonce: raw })).status, 200);
});

test('Google cold key fetch near five seconds leaves time for the nonce RPC', async (t) => {
  t.mock.timers.enable({ apis: ['Date'], now: 1_800_000_000_100 });
  const raw = nonce(), idToken = await token(raw);
  const h = await harness(async (...args) => {
    const key = await keys(...args);
    t.mock.timers.tick(4_999);
    return key;
  });
  const useNonce = h.store.useNonce;
  h.store.useNonce = async (...args) => {
    t.mock.timers.tick(1_000);
    return useNonce(...args);
  };
  assert.equal((await post(h.router, '/google', { idToken, rawNonce: raw })).status, 200);
});

test('Google token age is capped at 540 seconds plus clock tolerance', async (t) => {
  t.mock.timers.enable({ apis: ['Date'], now: 1_800_000_000_000 });
  const h = await harness();
  const raw = nonce();
  const idToken = await token(raw, { iat: Math.floor(Date.now() / 1000) - 551 });
  const before = (await db.query('SELECT count(*) FROM refresh_tokens')).rows;
  const answer = await post(h.router, '/google', { idToken, rawNonce: raw });
  assert.equal(answer.status, 401);
  assert.equal(answer.body.error.code, 'invalid_credentials');
  assert.deepEqual((await db.query('SELECT count(*) FROM refresh_tokens')).rows, before);
});

test('Google accepts a token exactly 540 seconds plus clock tolerance old', async (t) => {
  t.mock.timers.enable({ apis: ['Date'], now: 1_800_000_000_000 });
  const h = await harness();
  const raw = nonce();
  const idToken = await token(raw, { iat: Math.floor(Date.now() / 1000) - 550 });
  const answer = await post(h.router, '/google', { idToken, rawNonce: raw });
  assert.equal(answer.status, 200);
  AuthResponse.parse(answer.body.data);
});

test('bad claims, algorithms, signatures and nonces issue no sessions', async () => {
  const h = await harness();
  const raw = nonce();
  const bad = await Promise.all([
    token(raw, { aud: 'wrong' }), token(raw, { iss: 'wrong' }), token(raw, { exp: 1 }),
    token(raw, { nonce: undefined }), token(raw, { nonce: 'wrong' }), token(raw, {}, otherKey),
    token(raw, { sub: undefined }), token(raw, { exp: undefined }),
    token(raw, { iat: undefined }), token(raw, { iat: 'invalid' as unknown as number }),
    token(raw, { iat: Math.floor(Date.now() / 1000) - 601 }),
    token(raw, { iat: Math.floor(Date.now() / 1000) + 60 }),
    new jose.SignJWT({}).setProtectedHeader({ alg: 'HS256' }).sign(new TextEncoder().encode('fixture-shared-key')),
  ]);
  bad.push(new jose.UnsecuredJWT({}).encode());
  const before = await db.query('SELECT count(*) FROM refresh_tokens');
  for (const idToken of bad) {
    const answer = await post(h.router, '/google', { idToken, rawNonce: raw });
    assert.equal(answer.status, 401);
    assert.equal(answer.body.error.code, 'invalid_credentials');
  }
  assert.deepEqual((await db.query('SELECT count(*) FROM refresh_tokens')).rows, before.rows);
});

test('empty audiences reject before fetching keys; unreachable keys remain a 5xx', async () => {
  let fetches = 0;
  const h = await harness(async () => { fetches++; throw new Error('fetch failed'); });
  const raw = nonce(), idToken = await token(raw);
  const ids = [...config.google.signInClientIds];
  try {
    config.google.signInClientIds.splice(0);
    assert.equal((await post(h.router, '/google', { idToken, rawNonce: raw })).status, 401);
    assert.equal(fetches, 0);
  } finally { config.google.signInClientIds.splice(0, Infinity, ...ids); }
  assert.equal((await post(h.router, '/google', { idToken, rawNonce: raw })).status, 500);
});

test('concurrent first sign-ins create one account and never auto-link by email', async () => {
  const { findOrCreateAppleAccount } = await import('../src/services/users.js');
  const apple = await findOrCreateAppleAccount(accountsDb(), 'users', 'apple-same-email', { email });
  const h = await harness();
  const a = nonce(), b = nonce();
  const answers = await Promise.all([a, b].map(async (raw) => post(h.router, '/google', {
    idToken: await token(raw, { sub: 'google-race' }), rawNonce: raw,
  })));
  for (const answer of answers) assert.equal(answer.status, 200);
  assert.equal(answers[0]!.body.data.user.id, answers[1]!.body.data.user.id);
  assert.notEqual(answers[0]!.body.data.user.id, apple.userId);
  assert.deepEqual(answers.map((a) => a.body.data.user.isNew).sort(), [false, true]);
});

test('Google-only deletion completes with Apple revocation enabled and never calls Apple', async () => {
  const { createAccountDeletion } = await import('../src/account/deletion.js');
  const { supabaseDeletionStore } = await import('../src/account/store.js');
  const { supabaseAccountSummary } = await import('../src/account/summary.js');
  const h = await harness();
  const raw = nonce();
  const signedIn = await post(h.router, '/google', { idToken: await token(raw, { sub: 'google-delete' }), rawNonce: raw });
  const userId = signedIn.body.data.user.id as string;
  const summary = await supabaseAccountSummary(pgliteRpc(db), { appleRevokeEnabled: true }).read(userId);
  assert.equal(summary.signedInWith, 'google');
  assert.equal(summary.deletion.needsAppleConfirmation, false);
  const unexpected = () => { throw new Error('Google-only deletion must not call Apple'); };
  const deletion = createAccountDeletion({
    store: supabaseDeletionStore(pgliteRpc(db)),
    apple: { exchange: unexpected, seal: unexpected, open: unexpected, revoke: unexpected },
    brain: { sweep: async () => ({ kind: 'ok', grantsFailed: 0, objectsSkipped: 0 }) },
    diagnostics: { deleteFor: async () => 0 }, now: Date.now, report: unexpected,
    schedule: () => undefined, log: () => undefined,
  });
  const requested = await deletion.request({ userId });
  assert.equal(await deletion.runNow(requested.id), 'finished');
  assert.equal(await h.users(userId), null);
  const result = await db.query('SELECT state, apple FROM account_deletions WHERE id = $1', [requested.id]);
  assert.deepEqual(result.rows, [{ state: 'deleted', apple: 'skipped' }]);
});

test('both Google issuers and configured audiences work; only boolean-verified emails are used', async () => {
  const { verifyGoogleSignIn } = await import('../src/services/google-auth.js');
  for (const iss of ['accounts.google.com', 'https://accounts.google.com']) {
    for (const aud of config.google.signInClientIds) {
      const verified = await verifyGoogleSignIn(await token(nonce(), { iss, aud }), keys);
      assert.equal(verified.email, email);
      assert.equal(verified.firstName, 'Sam');
    }
  }
  for (const email_verified of [false, 'true', undefined]) {
    assert.equal((await verifyGoogleSignIn(await token(nonce(), { email_verified }), keys)).email, undefined);
  }
});

test('Google body is strict, nonce is bounded, and rate limits match Apple', async () => {
  const { router } = await harness();
  const raw = nonce(), idToken = await token(raw);
  for (const body of [{ idToken, rawNonce: 'short' }, { idToken, rawNonce: 'x'.repeat(129) },
    { idToken: '', rawNonce: raw }, { idToken, rawNonce: raw, email }, { rawNonce: raw }]) {
    assert.equal((await post(router, '/google', body)).status, 400);
  }
  for (let i = 5; i < 30; i++) await post(router, '/google', {});
  assert.equal((await post(router, '/google', {})).status, 429);
});

test('migration 045 is idempotent (production already has it) and enforces at least one unique provider identity', async () => {
  await applyMigration(db, '045_google_identity.sql');
  await applyMigration(db, '045_google_identity.sql');
  // The numbered migration is the hand-applied contract SQL, then 028's privileges for the two functions restated.
  const statements = (file: string) => readFileSync(file, 'utf8').split('\n').filter((l) => !l.startsWith('--')).join('\n').trim();
  const migration = statements('../supabase/migrations/045_google_identity.sql');
  const contract = statements('../docs/team/contracts/google-identity-migration.sql');
  assert.ok(migration.startsWith(contract));
  assert.deepEqual(migration.slice(contract.length).trim().split('\n'), [
    'REVOKE ALL ON FUNCTION account_deletion_prepare(UUID) FROM PUBLIC, anon, authenticated;',
    'REVOKE ALL ON FUNCTION lock_account_for_deletion(UUID, TIMESTAMPTZ, BOOLEAN, TEXT) FROM PUBLIC, anon, authenticated;',
    'GRANT EXECUTE ON FUNCTION account_deletion_prepare(UUID) TO service_role;',
    'GRANT EXECUTE ON FUNCTION lock_account_for_deletion(UUID, TIMESTAMPTZ, BOOLEAN, TEXT) TO service_role;',
  ]);
  await assert.rejects(db.query('INSERT INTO users (email) VALUES ($1)', [email]), (err: unknown) => (err as { code: string }).code === '23514');
  await assert.rejects(db.query("INSERT INTO users (google_user_id) VALUES ('google-subject')"), (err: unknown) => (err as { code: string }).code === '23505');
});

// Review of #410: 045 redefines two SECURITY DEFINER functions; only service_role may call them, even on a
// database where they were dropped first (a fresh CREATE gives EXECUTE to PUBLIC until it is revoked).
test('migration 045 leaves the two deletion functions callable by service_role only', async () => {
  const signatures = ['account_deletion_prepare(uuid)', 'lock_account_for_deletion(uuid, timestamptz, boolean, text)'];
  const privileges = async (target: PGlite) => (await target.query<{ fn: string; role: string; can: boolean }>(
    `SELECT f AS fn, r AS role, has_function_privilege(r, f, 'EXECUTE') AS can
       FROM unnest($1::text[]) AS f, unnest(ARRAY['anon', 'authenticated', 'service_role']) AS r ORDER BY 1, 2`, [signatures])).rows;
  const expected = signatures.flatMap((fn) => [{ fn, role: 'anon', can: false }, { fn, role: 'authenticated', can: false }, { fn, role: 'service_role', can: true }]);
  assert.deepEqual(await privileges(db), expected);
  const dropped = await freshDatabase({ before: '045_google_identity.sql' });
  try {
    await dropped.exec('DROP FUNCTION account_deletion_prepare(UUID); DROP FUNCTION lock_account_for_deletion(UUID, TIMESTAMPTZ, BOOLEAN, TEXT);');
    await applyMigration(dropped, '045_google_identity.sql');
    assert.deepEqual(await privileges(dropped), expected);
  } finally {
    await dropped.close();
  }
});

test('over HTTP Google uses the existing invite gate, access tokens and refresh flow', async () => {
  const { startHarness } = await import('./support/harness.js');
  const { verifyGoogleSignIn } = await import('../src/services/google-auth.js');
  const { findOrCreateAppleAccount, findOrCreateGoogleAccount } = await import('../src/services/users.js');
  const h = await startHarness({
    now: Date.now(), sessions: supabaseSessionStore(pgliteRpc(db)), userLookup: userLookupWith(pgliteQuery(db)),
    verifyGoogle: (value) => verifyGoogleSignIn(value, keys),
    accounts: {
      findOrCreateApple: (sub, profile) => findOrCreateAppleAccount(accountsDb(), 'users', sub, profile),
      findOrCreateGoogle: (sub, profile) => findOrCreateGoogleAccount(accountsDb(), 'users', sub, profile),
    },
  });
  try {
    const raw = nonce(), idToken = await token(raw, { sub: 'google-http' });
    const signedIn = await h.request('POST', '/v2/auth/google', { idToken, rawNonce: raw });
    assert.equal(signedIn.status, 200);
    const data = AuthResponse.parse((signedIn.body as { data: unknown }).data);
    assert.equal(data.access.state, 'waitlisted');
    const headers = { Authorization: `Bearer ${data.accessToken}` };
    const gated = await h.request('GET', '/v2/ping', undefined, headers);
    assert.equal(gated.status, 403);
    assert.equal((gated.body as { error: { code: string } }).error.code, 'invite_required');
    await db.query("UPDATE users SET access = 'member' WHERE id = $1", [data.user.id]);
    assert.equal((await h.request('GET', '/v2/ping', undefined, headers)).status, 200);
    const refreshed = await h.request('POST', '/v2/auth/refresh', { refreshToken: data.refreshToken });
    assert.equal(refreshed.status, 200);
    const next = AuthResponse.parse((refreshed.body as { data: unknown }).data);
    assert.equal((await h.request('GET', '/v2/ping', undefined, { Authorization: `Bearer ${next.accessToken}` })).status, 200);
    for (const value of [idToken, raw, hashNonce(raw), email, data.accessToken, data.refreshToken]) {
      assert.equal(h.logLines.join('\n').includes(value), false, 'credentials must not reach logs');
    }
  } finally { await h.close(); }
});

// Runs without a socket, including in the builder sandbox.
test('POST /v2/auth/google is mounted alongside Apple and the pinned door list matches', async () => {
  const router = createSessionRouter({ auth: (_req, _res, next) => next() } as SessionRouteDeps);
  assert.ok(router.stack.some((layer) => layer.route?.path === '/google'));
  const fixture = JSON.parse(readFileSync('../docs/team/contracts/fixtures/00/doors.json', 'utf8')) as { doors: { method: string; path: string }[] };
  assert.ok(fixture.doors.some((door) => door.method === 'POST' && door.path === '/v2/auth/google'));
  const { createApp } = await import('../src/app.js');
  const { listV2Doors } = await import('../src/doors/doorlist.js');
  const app = createApp({
    agent: {} as AppDeps['agent'], diagnostics: {} as AppDeps['diagnostics'],
    access: {} as AppDeps['access'], invites: {} as AppDeps['invites'],
    entries: {} as AppDeps['entries'],
    now: Date.now, users: async () => null,
  });
  assert.deepEqual(listV2Doors(app), fixture.doors);
});
