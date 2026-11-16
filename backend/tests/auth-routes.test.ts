import assert from 'node:assert/strict';
import type { AddressInfo } from 'node:net';
import test from 'node:test';
import express from 'express';
import type { AuthUser } from '../src/types/index.js';

/**
 * Security sweep 15 Nov, V1: the old /auth/signin and /auth/refresh are retired. They issued the old 30-day
 * token, which skipped the invite gate and outlived sign-out. They now answer 410 and issue nothing, and
 * never reach Apple or the user table.
 */
async function startAuth() {
  const { createAuthRouter } = await import('../src/routes/auth.js');
  const created: string[] = [];
  const issued: string[] = [];
  const app = express();
  app.use(express.json());
  app.use('/auth', createAuthRouter({
    getOrCreateUser: async (appleUserId: string): Promise<AuthUser> => { created.push(appleUserId); return { id: 'user-1', appleUserId }; },
    generateToken: (user) => { issued.push(user.id); return 'test-token'; },
    isProduction: true,
  }));
  const server = app.listen(0, '127.0.0.1');
  await new Promise<void>((resolve) => server.once('listening', () => resolve()));
  const { port } = server.address() as AddressInfo;
  const post = async (path: string, body: unknown) => {
    const res = await fetch(`http://127.0.0.1:${port}${path}`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body),
    });
    return { status: res.status, body: await res.json() };
  };
  return { post, created, issued, close: () => new Promise<void>((resolve) => server.close(() => resolve())) };
}

const SIGN_IN = { appleUserId: 'apple-1', identityToken: 'test-identity-token' };

test('the old sign-in and refresh are retired: 410, no account made, no token issued', async () => {
  const { RETIRED_BODY } = await import('../src/routes/auth.js');
  const auth = await startAuth();
  try {
    for (const path of ['/auth/signin', '/auth/refresh']) {
      const res = await auth.post(path, SIGN_IN);
      assert.equal(res.status, 410, path);
      assert.deepEqual(res.body, RETIRED_BODY, path);
    }
    assert.deepEqual(auth.created, [], 'no user is looked up or made');
    assert.deepEqual(auth.issued, [], 'no old-shape token is issued');
  } finally {
    await auth.close();
  }
});

test('the development-only test user is still 404 in production', async () => {
  const auth = await startAuth();
  try {
    const res = await auth.post('/auth/dev/test-user', { key: 'month' });
    assert.equal(res.status, 404);
    assert.deepEqual(auth.issued, []);
  } finally {
    await auth.close();
  }
});
