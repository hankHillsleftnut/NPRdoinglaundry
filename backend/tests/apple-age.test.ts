import assert from 'node:assert/strict';
import test, { before, after } from 'node:test';
import type { Request, Response, Router } from 'express';
import type { JWTVerifyGetKey, JWTPayload } from 'jose';
import { verifyAppleSignIn } from '../src/services/apple-auth.js';
import { createSessionRouter } from '../src/sessions/routes.js';
import { supabaseSessionStore } from '../src/sessions/store.js';
import { hashNonce } from '../src/sessions/tokens.js';
import { MemoryLimiter } from '../src/doors/limits.js';
import { config } from '../src/utils/config.js';
import { userLookupWith } from '../src/middleware/auth.js';
import { freshDatabase, insertUser, type PGlite } from './support/database.js';
import { pgliteRpc } from './support/pglite-rpc.js';
import { pgliteQuery } from './support/pglite-query.js';

let db: PGlite;
let userId: string;
let jose: typeof import('jose');
let keys: JWTVerifyGetKey;
let privateKey: Awaited<ReturnType<typeof import('jose')['generateKeyPair']>>['privateKey'];
let sequence = 0;
const nonce = () => `apple-age-nonce-${String(++sequence).padStart(16, '0')}`;

before(async () => {
  jose = await import('jose');
  const pair = await jose.generateKeyPair('RS256', { extractable: true });
  privateKey = pair.privateKey;
  keys = jose.createLocalJWKSet({ keys: [{ ...await jose.exportJWK(pair.publicKey), alg: 'RS256' }] });
  db = await freshDatabase();
  userId = await insertUser(db, 'apple-age-subject');
});
after(async () => { await db?.close(); });

function token(raw: string, claims: JWTPayload = {}) {
  const now = Math.floor(Date.now() / 1000);
  return new jose.SignJWT({ sub: 'apple-age-subject', iss: 'https://appleid.apple.com', aud: config.apple.clientId,
    iat: now, exp: now + 3600, nonce: hashNonce(raw), ...claims })
    .setProtectedHeader({ alg: 'RS256' }).sign(privateKey);
}

// Real verifier and nonce SQL, without sockets or remote Apple keys.
function harness(keySet: JWTVerifyGetKey = keys) {
  const store = supabaseSessionStore(pgliteRpc(db));
  let accounts = 0;
  const router = createSessionRouter({ store, users: userLookupWith(pgliteQuery(db)), now: Date.now,
    secret: config.jwt.secret, limiter: new MemoryLimiter(), log: { door() {} },
    auth: (_req, _res, next) => next(), reportBug() {},
    verifyApple: (value) => verifyAppleSignIn(value, keySet),
    verifyGoogle: async () => { throw new Error('not Google'); },
    accounts: {
      async findOrCreateApple() { accounts++; return { userId, isNew: false }; },
      async findOrCreateGoogle() { throw new Error('not Google'); },
    },
  });
  return { router, store, accounts: () => accounts };
}

function post(router: Router, identityToken: string, rawNonce: string): Promise<{ status: number; body: any }> {
  return new Promise((resolve, reject) => {
    let status = 200;
    const res = { status(n: number) { status = n; return this; }, setHeader() {},
      json(body: unknown) { resolve({ status, body }); } } as unknown as Response;
    router({ method: 'POST', url: '/apple', body: { identityToken, rawNonce, authorizationCode: 'fixture-code' },
      ip: '127.0.0.1', headers: {} } as Request, res,
    (err?: unknown) => err ? reject(err) : resolve({ status: 404, body: {} }));
  });
}

test('Apple requires numeric iat, limits age, and accepts fresh and slightly future tokens', async (t) => {
  t.mock.timers.enable({ apis: ['Date'], now: 1_800_000_000_100 });
  const now = Math.floor(Date.now() / 1000);
  for (const [iat, status] of [[undefined, 401], ['invalid', 401], [now - 551, 401],
    [now + 11, 401], [now - 550, 200], [now, 200], [now + 10, 200]] as const) {
    const h = harness(), raw = nonce();
    const answer = await post(h.router, await token(raw, { iat: iat as number }), raw);
    assert.equal(answer.status, status, `iat ${iat}`);
    if (status === 401) {
      assert.equal(answer.body.error.code, 'invalid_credentials');
      assert.equal(h.accounts(), 0);
    }
  }
});

test('Apple replay is refused at nonce expiry and after SQL cleanup while exp is still valid', async (t) => {
  t.mock.timers.enable({ apis: ['Date'], now: 1_800_000_000_100 });
  const h = harness(), raw = nonce();
  const identityToken = await token(raw, { iat: Math.floor(Date.now() / 1000) + 10 });
  assert.equal((await post(h.router, identityToken, raw)).status, 200);
  assert.equal((await post(h.router, identityToken, raw)).status, 401);
  const before = (await db.query('SELECT count(*) FROM refresh_tokens')).rows;
  t.mock.timers.tick(600_500);
  await h.store.useNonce(hashNonce(nonce()), new Date().toISOString());
  assert.deepEqual((await db.query('SELECT nonce_hash FROM auth_nonces WHERE nonce_hash = $1', [hashNonce(raw)])).rows, []);
  const replay = await post(h.router, identityToken, raw);
  assert.equal(replay.status, 401);
  assert.equal(replay.body.error.code, 'invalid_credentials');
  assert.deepEqual((await db.query('SELECT count(*) FROM refresh_tokens')).rows, before);
});

for (const phase of ['keys', 'nonce'] as const) {
  test(`Apple ${phase} latency respects the 15-second request budget`, async (t) => {
    t.mock.timers.enable({ apis: ['Date'], now: 1_800_000_000_100 });
    for (const duration of [14_999, 15_000, 15_001, 601_000]) {
      const raw = nonce();
      // A long key fetch can make an initially future token valid by verification time.
      const identityToken = await token(raw, {
        iat: Math.floor(Date.now() / 1000) + (phase === 'keys' && duration > 600_000 ? 601 : 0),
      });
      const h = harness(phase === 'keys' ? async (...args) => {
        const key = await keys(...args);
        t.mock.timers.tick(duration);
        return key;
      } : keys);
      if (phase === 'nonce') {
        const useNonce = h.store.useNonce;
        h.store.useNonce = async (...args) => { t.mock.timers.tick(duration); return useNonce(...args); };
      }
      const answer = await post(h.router, identityToken, raw);
      assert.equal(answer.status, duration <= 15_000 ? 200 : phase === 'keys' ? 504 : 401);
      if (duration > 15_000) {
        assert.equal(answer.body.error.code, phase === 'keys' ? 'upstream_timeout' : 'invalid_credentials');
        assert.equal(h.accounts(), 0);
        if (phase === 'nonce') {
          const before = (await db.query('SELECT count(*) FROM refresh_tokens')).rows;
          assert.equal((await db.query('SELECT nonce_hash FROM auth_nonces WHERE nonce_hash = $1', [hashNonce(raw)])).rows.length, 1);
          const replay = await post(h.router, identityToken, raw);
          assert.equal(replay.status, 401);
          assert.equal(replay.body.error.code, 'invalid_credentials');
          assert.equal(h.accounts(), 0);
          assert.deepEqual((await db.query('SELECT count(*) FROM refresh_tokens')).rows, before);
        }
      }
    }
  });
}
