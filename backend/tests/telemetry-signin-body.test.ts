/**
 * f064 (review of B.test-signin): a bug report (Sentry event) must never carry a sign-in door's request body.
 * Sentry's Node SDK attaches the incoming body to every event by default; for `/v2/auth/*` that body is the
 * test sign-in's secret, an Apple or Google identity token with its nonce, or a refresh token.
 *
 * The second test is the real thing end to end: Sentry running with the server's own options, the real app,
 * a sign-in door that fails unexpectedly, and every byte Sentry would send read back.
 */
import assert from 'node:assert/strict';
import test from 'node:test';
import * as Sentry from '@sentry/node';
import { isSignInPath, sentryOptions, withoutSignInBody } from '../src/services/telemetry.js';

// Built from repeated words, so nothing here looks like (or is) a real key.
const SECRET = 'invented-'.repeat(4) + 'word';
const KEY = 'sentry-probe-key';

test('which paths are sign-in doors: /v2/auth/* and the old /auth/*, with or without a host or a query', () => {
  for (const url of ['/v2/auth/test', '/v2/auth/apple', '/v2/auth/google', '/v2/auth/refresh', '/v2/auth/signout', '/auth/signin', '/auth/refresh',
    'https://retrospect-api.example/v2/auth/test', 'http://localhost:3000/v2/auth/test?x=1', '/v2/auth', '/V2/Auth/Test']) {
    assert.equal(isSignInPath(url), true, url);
  }
  for (const url of ['/v2/entries', '/v2/authors', '/health', '/v2/meta', '/authentic', undefined, '']) {
    assert.equal(isSignInPath(url), false, String(url));
  }
});

test('an event from a sign-in door loses its body, cookies and query; any other door keeps its body', () => {
  const body = JSON.stringify({ secret: SECRET, key: KEY });
  const signIn = withoutSignInBody({ request: { url: 'http://localhost/v2/auth/test', method: 'POST', data: body, cookies: { a: 'b' }, query_string: 'secret=x' } });
  assert.deepEqual(signIn.request, { url: 'http://localhost/v2/auth/test', method: 'POST' });
  const other = withoutSignInBody({ request: { url: 'http://localhost/v2/entries', method: 'POST', data: '{"text":"x"}' } });
  assert.equal(other.request?.data, '{"text":"x"}');
  assert.deepEqual(withoutSignInBody({}), {});
});

test('end to end: a test sign-in that fails unexpectedly reports the bug to Sentry without the secret or the key', async () => {
  const sent: string[] = [];
  Sentry.init({
    ...sentryOptions({ SENTRY_DSN: 'https://public@sentry.invalid/1', SENTRY_TRACES_SAMPLE_RATE: '1' }),
    transport: () => ({
      send: async (envelope) => {
        sent.push(JSON.stringify(envelope));
        return {};
      },
      flush: async () => true,
    }),
  });
  // Loaded after Sentry starts, as server.ts does (telemetry is its first import).
  const { startHarness } = await import('./support/harness.js');
  const h = await startHarness({
    sessions: {} as never,
    testSignIn: { secret: SECRET, keys: [KEY] },
    accounts: { async findOrCreateApple() { throw new Error('the database is slow today'); } },
  });
  try {
    // A real request over a real socket, so Sentry's own HTTP hooks see the body the way they do in production.
    const res = await h.request('POST', '/v2/auth/test', { secret: SECRET, key: KEY });
    assert.equal(res.status, 500, 'the door failed in an unexpected way, which is what gets reported');
    await Sentry.flush(2000);
    const all = sent.join('\n');
    assert.ok(all.includes('the database is slow today'), 'the bug itself was reported');
    assert.ok(all.includes('auth.test'), 'with the door it came from');
    assert.equal(all.includes(SECRET), false, 'the secret left in a Sentry event');
    assert.equal(all.includes(KEY), false, 'the account key left in a Sentry event');
    // Every item Sentry would send (the error, and the trace of the request): none carries a request body.
    const requests = sent.flatMap((envelope) => (JSON.parse(envelope) as [unknown, Array<[unknown, { request?: Record<string, unknown> }]>])[1])
      .map(([, payload]) => payload?.request).filter((request) => request !== undefined);
    assert.ok(requests.length > 0, 'the report says which request it was');
    for (const request of requests) assert.equal('data' in request!, false, 'no request body of any kind for a sign-in door');
  } finally {
    await h.close();
    await Sentry.close(2000);
  }
});
