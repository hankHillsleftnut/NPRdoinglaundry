/**
 * Security sweep 15 Nov, V1: the old sign-in and the old paid routes skipped the invite gate, and their
 * 30-day token outlived sign-out.
 *
 *  - The old paid routes (/claude, /podcasts, /pipeline, /speech) are dead in the live app: retired, 410,
 *    before any sign-in check, and they reach nothing.
 *  - The old routes still mounted (/content, /goals, /profile, /integrations, /graph) refuse the waitlisted
 *    and the suspended, as the /v2 doors do.
 *  - In production the old 30-day token shape is refused everywhere (old routes and /v2): it has no token
 *    version and no session, so signing out could never end it. Only the 15-minute access token works, and
 *    a bumped token_version ends it.
 */
import assert from 'node:assert/strict';
import test from 'node:test';
import jwt from 'jsonwebtoken';
import { issueAccessToken } from '../src/sessions/tokens.js';
import { RETIRED_BODY } from '../src/routes/auth.js';
import { startHarness } from './support/harness.js';

const MEMBER = '11111111-1111-4111-8111-111111111111';
const WAITLISTED = '22222222-2222-4222-8222-222222222222';
const SUSPENDED = '33333333-3333-4333-8333-333333333333';
const SECRET = process.env.JWT_SECRET ?? '';

async function production() {
  const h = await startHarness({ oldTokens: false });
  h.users.set(MEMBER, { id: MEMBER, appleUserId: 'apple-m', tokenVersion: 1, access: 'member' });
  h.users.set(WAITLISTED, { id: WAITLISTED, appleUserId: 'apple-w', tokenVersion: 1, access: 'waitlisted' });
  h.users.set(SUSPENDED, { id: SUSPENDED, appleUserId: 'apple-s', tokenVersion: 1, access: 'suspended' });
  const access = (userId: string, tokenVersion = 1) => ({ Authorization: `Bearer ${issueAccessToken({ userId, tokenVersion }, SECRET, h.clock.now).token}` });
  const oldShape = (userId: string) => ({
    Authorization: `Bearer ${jwt.sign({ userId, appleUserId: 'apple-m', iat: Math.floor(h.clock.now / 1000) }, SECRET, { expiresIn: '30d' })}`,
  });
  return { h, access, oldShape };
}

const quiet = async <T>(fn: () => Promise<T>): Promise<T> => {
  const error = console.error;
  console.error = () => undefined;
  try { return await fn(); } finally { console.error = error; }
};

test('the old paid routes are retired: 410 for anyone, signed in or not, and nothing is called', async () => {
  const { h, access } = await production();
  try {
    for (const [method, path] of [['POST', '/claude/generate'], ['POST', '/podcasts/generate'], ['GET', '/podcasts'], ['GET', '/podcasts/latest'],
      ['POST', '/pipeline/run'], ['GET', '/pipeline/insights'], ['POST', '/speech/synthesize']] as const) {
      for (const headers of [{}, access(MEMBER)]) {
        const res = await h.request(method, path, method === 'POST' ? { prompt: 'hello', text: 'hello' } : undefined, headers);
        assert.equal(res.status, 410, `${method} ${path}`);
        assert.deepEqual(res.body, RETIRED_BODY, `${method} ${path}`);
      }
    }
    assert.deepEqual(h.agentCalls, [], 'nothing reached the brain');
  } finally {
    await h.close();
  }
});

// TestFlight audit M3 (3 Dec): the old goal routes that called OpenAI with no per-user cap answer 410 to a member on
// the real 15-minute token, and reach nothing.
test('the old goal model routes are retired: 410 for a signed-in member, and nothing is called', async () => {
  const { h, access } = await production();
  try {
    for (const path of ['/goals/extract', '/goals/extract-and-save', '/goals/synthesize']) {
      const res = await h.request('POST', path, { text: 'i want to run a marathon' }, access(MEMBER));
      assert.equal(res.status, 410, path);
      assert.deepEqual(res.body, RETIRED_BODY, path);
    }
    assert.deepEqual(h.agentCalls, [], 'nothing reached the brain');
  } finally {
    await h.close();
  }
});

test('the old sign-in is retired in the real app too: 410, and no token in the answer', async () => {
  const { h } = await production();
  try {
    for (const path of ['/auth/signin', '/auth/refresh']) {
      const res = await h.request('POST', path, { appleUserId: 'apple-1', identityToken: 'test-identity-token' });
      assert.equal(res.status, 410, path);
      assert.equal(JSON.stringify(res.body).includes('token"'), false);
    }
  } finally {
    await h.close();
  }
});

test('the old routes refuse the waitlisted and the suspended, as the /v2 doors do', async () => {
  const { h, access } = await production();
  try {
    const waitlisted = await h.request('GET', '/content', undefined, access(WAITLISTED));
    assert.equal(waitlisted.status, 403);
    assert.deepEqual(waitlisted.body, { success: false, error: 'An invite is needed' });
    const suspended = await h.request('GET', '/goals', undefined, access(SUSPENDED));
    assert.equal(suspended.status, 403);
    assert.deepEqual(suspended.body, { success: false, error: 'This account is suspended' });
    for (const path of ['/content', '/goals', '/profile', '/integrations', '/graph/nodes']) {
      const res = await quiet(() => h.request('GET', path, undefined, access(WAITLISTED)));
      assert.equal(res.status, 403, path);
    }
    // A member gets past the gate (the route itself then fails on the closed test database, never a 401 or 403).
    const member = await quiet(() => h.request('GET', '/content', undefined, access(MEMBER)));
    assert.equal([401, 403, 410].includes(member.status), false, `a member was refused: ${member.status}`);
  } finally {
    await h.close();
  }
});

test('in production the old 30-day token is refused on the old routes and on /v2, even for a member', async () => {
  const { h, access, oldShape } = await production();
  try {
    const old = await h.request('GET', '/content', undefined, oldShape(MEMBER));
    assert.equal(old.status, 401);
    assert.deepEqual(old.body, { success: false, error: 'Invalid or expired token' });
    assert.equal((await h.request('GET', '/v2/ping', undefined, oldShape(MEMBER))).status, 401);
    assert.equal((await h.request('GET', '/v2/ping', undefined, access(MEMBER))).status, 200, 'the access token works');
  } finally {
    await h.close();
  }
});

test('a bumped token_version ends the access token on the old routes too', async () => {
  const { h, access } = await production();
  try {
    const before = access(MEMBER);
    h.users.set(MEMBER, { ...h.users.get(MEMBER)!, tokenVersion: 2 });
    const res = await h.request('GET', '/content', undefined, before);
    assert.equal(res.status, 401);
    assert.deepEqual(res.body, { success: false, error: 'Invalid or expired token' });
  } finally {
    await h.close();
  }
});

test('outside production the old shape still works for the development-only test user', async () => {
  const h = await startHarness();
  try {
    assert.equal((await h.request('GET', '/v2/ping', undefined, { Authorization: `Bearer ${h.asUser(MEMBER)}` })).status, 200);
  } finally {
    await h.close();
  }
});

test('review L4: development-only doors fail closed; only an explicit development or test NODE_ENV opens them', async () => {
  const { allowsDevOnly } = await import('../src/utils/config.js');
  assert.equal(allowsDevOnly({ NODE_ENV: 'development' }), true);
  assert.equal(allowsDevOnly({ NODE_ENV: 'test' }), true);
  for (const env of [{}, { NODE_ENV: '' }, { NODE_ENV: 'production' }, { NODE_ENV: 'prod' }, { NODE_ENV: 'staging' },
    { NODE_ENV: 'development', RETROSPECT_ENV: 'production' }]) {
    assert.equal(allowsDevOnly(env), false, JSON.stringify(env));
  }
});
