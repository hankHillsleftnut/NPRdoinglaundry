/**
 * B.test-signin over HTTP: POST /v2/auth/test on the real app, sessions on a real Postgres (PGlite).
 * The door is off unless a secret is configured, needs that secret, and reaches test accounts only.
 */
import assert from 'node:assert/strict';
import test, { before } from 'node:test';
import { asServiceRole, freshDatabase, insertUser, type PGlite } from './support/database.js';
import { pgliteRpc } from './support/pglite-rpc.js';
import { AuthResponse } from '../src/sessions/routes.js';
import { startHarness, type Harness } from './support/harness.js';
import { supabaseSessionStore, type SessionStore } from '../src/sessions/store.js';

let db: PGlite;
let store: SessionStore;
before(async () => {
  db = await freshDatabase();
  const raw = supabaseSessionStore(pgliteRpc(db));
  store = Object.fromEntries(Object.entries(raw).map(([k, fn]) => [k, (...a: unknown[]) => asServiceRole(db, () => (fn as (...x: unknown[]) => Promise<unknown>)(...a))])) as unknown as SessionStore;
});

// Invented for this file; nothing real is ever written in a test.
// Built from a repeated word, so nothing here looks like (or is) a real key: 40 characters.
const SECRET = 'invented-'.repeat(4) + 'word';

// The accounts these tests may open (the door's allow-list); `not-listed` is deliberately absent.
const KEYS = ['agent', 'agent-a', 'agent-log', 'month', 'fresh', 'a-b-1', 'no-access'];

async function harness(secret: string | null, keys: readonly string[] | null = KEYS, access: 'waitlisted' | null = 'waitlisted'): Promise<{ h: Harness; subjects: string[] }> {
  const bySub = new Map<string, string>();
  const subjects: string[] = [];
  const ref: { h?: Harness } = {};
  const h = await startHarness({
    sessions: store,
    testSignIn: secret === null ? null : { secret, ...(keys ? { keys } : {}) },
    verifyApple: async () => { throw new Error('test sign-in must never ask Apple'); },
    accounts: {
      async findOrCreateApple(sub) {
        subjects.push(sub);
        const existing = bySub.get(sub);
        if (existing) return { userId: existing, isNew: false };
        const id = await insertUser(db, sub);
        bySub.set(sub, id);
        ref.h!.users.set(id, { id, appleUserId: sub, tokenVersion: 0, ...(access ? { access } : {}) });
        return { userId: id, isNew: true };
      },
    },
  });
  ref.h = h;
  return { h, subjects };
}

const signIn = (h: Harness, body: unknown) => h.request('POST', '/v2/auth/test', body);
const code = (body: unknown) => (body as { error?: { code?: string } }).error?.code;
type SignedIn = { accessToken: string; refreshToken: string; user: { id: string; isNew: boolean }; access: { state: string } };
const data = (body: unknown) => (body as { data: SignedIn }).data;

test('with no secret configured the door does not exist: it answers like any unknown /v2 path, and no account is touched', async () => {
  const { h, subjects } = await harness(null);
  try {
    const res = await signIn(h, { secret: SECRET, key: 'agent' });
    const unknown = await h.request('POST', '/v2/auth/nothing-here', { secret: SECRET, key: 'agent' });
    assert.equal(res.status, 404);
    assert.deepEqual(res.body, unknown.body, 'no different from a path that was never built');
    assert.deepEqual(subjects, []);
  } finally {
    await h.close();
  }
});

test('production and unrecognized deployments never mount test sign-in, even with injected settings and a valid secret', async () => {
  const { config } = await import('../src/utils/config.js');
  // These are fabricated settings, assigned before any app is built; no shell values are read.
  const server = config.server as { nodeEnv: string };
  const app = config.app as { retrospectEnv: string | undefined };
  const settings = config.testSignIn as { secret: string | null };
  let accountCalls = 0;
  let sessionCalls = 0;
  const sessions = new Proxy({} as SessionStore, { get: () => async () => { sessionCalls += 1; throw new Error('session work must not run'); } });
  try {
    settings.secret = SECRET;
    for (const [nodeEnv, retrospectEnv] of [
      ['production', undefined], ['production', 'staging'], ['production', 'local'],
      ['test', 'production'], ['development', 'production'], ['test', 'preview'],
      ['prodution', 'staging'], ['Production', 'local'], ['preview', 'test'],
      [' production', 'staging'], ['production ', 'local'], ['TEST', 'test'], ['test ', 'test'],
      [' development', 'local'], ['', 'local'], ['local', 'local'], ['staging', 'staging'],
      ['test', 'Production'], ['test', ' production'], ['test', 'production '],
      ['test', 'Local'], ['test', 'local '], ['development', ' staging'], ['test', 'TEST'], ['test', ''],
    ]) {
      server.nodeEnv = nodeEnv!;
      app.retrospectEnv = retrospectEnv;
      for (const injected of [false, true]) {
        const h = await startHarness({
          sessions,
          ...(injected ? { testSignIn: { secret: SECRET, keys: ['agent'] } } : {}),
          // An injected version label cannot override the deployment's production boundary.
          versions: { minVersion: '1.0 (1)', latestVersion: '1.0 (1)', requireVersion: false, environment: 'local' },
          accounts: { async findOrCreateApple() { accountCalls += 1; return { userId: 'unused', isNew: true }; } },
        });
        try {
          const label = JSON.stringify({ nodeEnv, retrospectEnv, injected });
          assert.equal((await signIn(h, { secret: SECRET, key: 'agent' })).status, 404, label);
          assert.equal((await h.request('POST', '/v2/auth/test', { secret: SECRET, key: 'agent' }, {
            Authorization: `Bearer ${h.asUser('11111111-1111-4111-8111-111111111111')}`,
          })).status, 404, 'the route stays absent with a signed-in caller too');
          assert.equal(accountCalls, 0);
          assert.equal(sessionCalls, 0);
        } finally { await h.close(); }
      }
    }
  } finally {
    server.nodeEnv = 'test';
    app.retrospectEnv = 'test';
    settings.secret = null;
  }
});

test('recognized development/local, test and staging combinations may mount test sign-in with configured or injected settings', async () => {
  const { config } = await import('../src/utils/config.js');
  const server = config.server as { nodeEnv: string };
  const app = config.app as { retrospectEnv: string | undefined };
  const settings = config.testSignIn as { secret: string | null };
  try {
    settings.secret = SECRET;
    for (const nodeEnv of ['development', 'test']) {
      server.nodeEnv = nodeEnv;
      for (const environment of [undefined, 'local', 'test', 'staging']) {
        app.retrospectEnv = environment;
        for (const injected of [false, true]) {
          const h = await startHarness(injected ? { testSignIn: { secret: SECRET, keys: ['agent'] } } : {});
          try {
            assert.equal((await signIn(h, {})).status, 400, 'a mounted door validates its body');
          } finally { await h.close(); }
        }
      }
    }
  } finally {
    server.nodeEnv = 'test';
    app.retrospectEnv = 'test';
    settings.secret = null;
  }
});

test('the route is mounted only with a secret (the route list says so)', async () => {
  const { createSessionRouter } = await import('../src/sessions/routes.js');
  const deps = { store, users: async () => null, limiter: {} as never, now: () => 0, secret: 's', log: { door() {} }, auth: (() => {}) as never, reportBug() {}, verifyApple: (async () => ({})) as never, verifyGoogle: (async () => ({})) as never, accounts: {} as never };
  const off = createSessionRouter(deps);
  const on = createSessionRouter({ ...deps, testSignIn: { secret: SECRET } });
  const has = (router: { stack: Array<{ route?: { path?: string } }> }) => router.stack.some((layer) => layer.route?.path === '/test');
  assert.equal(has(off as never), false);
  assert.equal(has(on as never), true);
  // The 32-character floor is the door's own too: no caller can mount it with a weak secret.
  for (const weak of ['', 'short', 'x'.repeat(31)]) {
    assert.equal(has(createSessionRouter({ ...deps, testSignIn: { secret: weak } }) as never), false, `${weak.length} characters`);
  }
});

test('the right secret signs in a test account: a contract-shaped answer, a session that works, and the same account next time', async () => {
  const { h, subjects } = await harness(SECRET);
  try {
    const first = await signIn(h, { secret: SECRET, key: 'agent-a' });
    assert.equal(first.status, 200);
    const d = data(first.body);
    assert.equal(AuthResponse.safeParse(d).success, true, 'the answer matches contract 00 §3');
    assert.equal(d.user.isNew, true);
    assert.deepEqual(d.access, { state: 'waitlisted' }, 'a new test account starts where every account starts');

    const refreshed = await h.request('POST', '/v2/auth/refresh', { refreshToken: d.refreshToken });
    assert.equal(refreshed.status, 200, 'the refresh token is a real one');

    const again = data((await signIn(h, { secret: SECRET, key: 'agent-a' })).body);
    assert.equal(again.user.id, d.user.id);
    assert.equal(again.user.isNew, false);
    assert.deepEqual(subjects, ['dev-test-user:seed-agent-a', 'dev-test-user:seed-agent-a']);
  } finally {
    await h.close();
  }
});

test('it can only reach dev-test-user accounts, whatever the key', async () => {
  const { h, subjects } = await harness(SECRET);
  try {
    for (const key of ['month', 'fresh', 'a-b-1']) assert.equal((await signIn(h, { secret: SECRET, key })).status, 200);
    assert.equal(subjects.every((s) => s.startsWith('dev-test-user:seed-')), true);
    // Nothing that could name another account gets through the key's shape.
    for (const key of ['', 'A', 'a b', '../x', 'a:b', 'x'.repeat(33), '001234.real.apple.subject']) {
      const res = await signIn(h, { secret: SECRET, key });
      assert.equal(res.status, 400, key);
      assert.equal(code(res.body), 'invalid_request');
    }
    assert.equal(subjects.length, 3);
  } finally {
    await h.close();
  }
});

test('only the listed accounts can be opened: the list is the ceiling on how many accounts the secret can make', async () => {
  const { h, subjects } = await harness(SECRET, ['cap-a', 'cap-b']);
  try {
    assert.equal((await signIn(h, { secret: SECRET, key: 'cap-b' })).status, 200);
    for (const key of ['not-listed', 'month', 'cap-c', 'cap-']) {
      const res = await signIn(h, { secret: SECRET, key });
      assert.equal(res.status, 400, key);
      assert.equal(code(res.body), 'invalid_request');
    }
    assert.deepEqual(subjects, ['dev-test-user:seed-cap-b'], 'an unlisted key never reaches the accounts');
  } finally {
    await h.close();
  }
});

test('with no list given the door opens five named accounts and no others', async () => {
  const { DEFAULT_TEST_SIGN_IN_KEYS } = await import('../src/sessions/test-signin.js');
  assert.deepEqual([...DEFAULT_TEST_SIGN_IN_KEYS], ['agent', 'fresh', 'day-one', 'month', 'new-user']);
  const { h, subjects } = await harness(SECRET, null);
  try {
    assert.equal((await signIn(h, { secret: SECRET, key: 'not-listed' })).status, 400);
    assert.equal((await signIn(h, { secret: SECRET, key: 'agent-a' })).status, 400);
    assert.deepEqual(subjects, []);
  } finally {
    await h.close();
  }
});

test('TEST_SIGNIN_KEYS: a comma list of well-formed keys, at most 20; anything else falls back to the five', async () => {
  const { testSignInKeys } = await import('../src/utils/config.js');
  const { DEFAULT_TEST_SIGN_IN_KEYS } = await import('../src/sessions/test-signin.js');
  assert.deepEqual(testSignInKeys(undefined), [...DEFAULT_TEST_SIGN_IN_KEYS]);
  assert.deepEqual(testSignInKeys(''), [...DEFAULT_TEST_SIGN_IN_KEYS]);
  assert.deepEqual(testSignInKeys('agent, film-1 ,film-2'), ['agent', 'film-1', 'film-2']);
  assert.deepEqual(testSignInKeys('agent,Bad Key,../x,agent'), ['agent'], 'malformed and repeated entries are dropped');
  assert.deepEqual(testSignInKeys('Bad Key'), [...DEFAULT_TEST_SIGN_IN_KEYS], 'nothing usable is the default, never "everything"');
  assert.equal(testSignInKeys(Array.from({ length: 50 }, (_, i) => `k${i}`).join(',')).length, 20);
});

test('an account whose access is not known is reported as waitlisted, never as a member', async () => {
  // null, not undefined: undefined would fall back to the helper's default and the account would have an access state
  const { h } = await harness(SECRET, KEYS, null);
  try {
    const d = data((await signIn(h, { secret: SECRET, key: 'no-access' })).body);
    assert.deepEqual(d.access, { state: 'waitlisted' });
  } finally {
    await h.close();
  }
});

test('a wrong, short, or missing secret is refused and touches no account', async () => {
  const { h, subjects } = await harness(SECRET);
  try {
    for (const secret of ['wrong-secret-wrong-secret-wrong-secret!', SECRET.slice(0, -1), `${SECRET}x`, 'x']) {
      const res = await signIn(h, { secret, key: 'agent' });
      assert.equal(res.status, 401, secret.length.toString());
      assert.equal(code(res.body), 'invalid_credentials');
    }
    for (const body of [{ key: 'agent' }, { secret: '', key: 'agent' }, { secret: SECRET }, { secret: SECRET, key: 'agent', userId: 'someone' }, {}]) {
      assert.equal((await signIn(h, body)).status, 400);
    }
    assert.deepEqual(subjects, []);
  } finally {
    await h.close();
  }
});

test('tries are limited per address', async () => {
  const { h } = await harness(SECRET);
  try {
    let limited = 0;
    for (let i = 0; i < 80; i += 1) {
      const res = await signIn(h, { secret: 'wrong-secret-wrong-secret-wrong-secret!', key: 'agent' });
      if (res.status === 429) limited += 1;
    }
    assert.ok(limited > 0, 'guessing the secret runs into the limit');
  } finally {
    await h.close();
  }
});

test('the log line carries no secret and no token', async () => {
  const { h } = await harness(SECRET);
  try {
    const d = data((await signIn(h, { secret: SECRET, key: 'agent-log' })).body);
    await signIn(h, { secret: 'wrong-secret-wrong-secret-wrong-secret!', key: 'agent' });
    const all = h.logLines.join('\n');
    for (const hidden of [SECRET, 'wrong-secret', d.accessToken, d.refreshToken, 'dev-test-user']) assert.equal(all.includes(hidden), false, hidden);
    const lines = h.logLines.filter((l) => l.includes('auth.test')).map((l) => JSON.parse(l) as Record<string, unknown>);
    assert.equal(lines[0]!.status, 200);
    assert.equal(lines[0]!.userId, d.user.id);
    assert.equal(lines[1]!.status, 401);
  } finally {
    await h.close();
  }
});

test('TEST_SIGNIN_SECRET is off unless it is 32 characters or more', async () => {
  const { testSignInSecret, config } = await import('../src/utils/config.js');
  assert.equal(testSignInSecret(undefined), null);
  assert.equal(testSignInSecret(''), null);
  assert.equal(testSignInSecret('x'.repeat(31)), null);
  assert.equal(testSignInSecret(SECRET), SECRET);
  assert.equal(config.testSignIn.secret === null, true, 'the test environment leaves it off');
  assert.deepEqual(config.testSignIn.keys, ['agent', 'fresh', 'day-one', 'month', 'new-user']);
  assert.equal(config.journal.titlesEnabled, false);
});
