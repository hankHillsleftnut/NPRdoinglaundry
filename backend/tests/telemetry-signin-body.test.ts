/**
 * Bug reports and traces must never carry request bodies: credentials, questions and document titles.
 *
 * The transport test runs Sentry with the server's options and the real app, with failing sign-in and
 * search doors, and reads back every byte Sentry would send.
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

test('all doors lose request bodies; sign-in doors also lose cookies, query strings and URL fragments', () => {
  const body = JSON.stringify({ secret: SECRET, key: KEY });
  const signIn = withoutSignInBody({ request: { url: `http://localhost/v2/auth/test?secret=${SECRET}#${KEY}`, method: 'POST', data: body, cookies: { a: 'b' }, query_string: `secret=${SECRET}` } });
  assert.deepEqual(signIn.request, { url: 'http://localhost/v2/auth/test', method: 'POST' });
  for (const url of ['/v2/auth/test?secret=hidden#hidden', '/auth/refresh?token=hidden#hidden']) {
    assert.equal(withoutSignInBody({ request: { url } }).request.url, url.split('?')[0]);
  }
  const other = withoutSignInBody({ request: { url: 'http://localhost/v2/you/search/sources', method: 'POST', data: { query: 'invented private question' } } });
  assert.equal('data' in other.request, false);
  const serialized = JSON.stringify([signIn, other]);
  for (const hidden of [SECRET, KEY, 'invented private question']) assert.equal(serialized.includes(hidden), false);
  assert.deepEqual(withoutSignInBody({}), {});
});

test('event and transaction hooks drop bodies and authorization headers while retaining route, status and counts', async () => {
  const options = sentryOptions({});
  const event = () => ({
    type: undefined,
    transaction: 'POST /v2/you/search/sources',
    request: {
      url: 'https://example.invalid/v2/you/search/sources',
      data: { query: 'invented question', title: 'invented title', credential: SECRET },
      headers: { Authorization: `Bearer ${KEY}`, authorization: `Bearer ${KEY}`, 'Proxy-Authorization': `Basic ${KEY}`, 'Content-Type': 'application/json' },
    },
    contexts: { response: { status_code: 500 } },
    extra: { dropped: 2 },
  });
  assert.ok(options.beforeSend);
  assert.ok(options.beforeSendTransaction);
  const error = await options.beforeSend(event(), {});
  const transaction = await options.beforeSendTransaction({ ...event(), type: 'transaction', start_timestamp: 1, timestamp: 2, spans: [] }, {});
  for (const result of [error, transaction]) {
    assert.ok(result);
    assert.equal(result.transaction, 'POST /v2/you/search/sources');
    assert.equal(result.contexts?.response?.status_code, 500);
    assert.equal(result.extra?.dropped, 2);
    const serialized = JSON.stringify(result);
    for (const hidden of ['invented question', 'invented title', SECRET, KEY]) assert.equal(serialized.includes(hidden), false);
    assert.equal('data' in result.request!, false);
    assert.deepEqual(result.request?.headers, { 'Content-Type': 'application/json' });
  }
});

test('Sentry RequestData cannot send an incoming bearer credential in an error envelope', async () => {
  const sent: string[] = [];
  Sentry.init({
    ...sentryOptions({ SENTRY_DSN: 'https://public@sentry.invalid/1', SENTRY_TRACES_SAMPLE_RATE: '0' }),
    transport: () => ({
      send: async (envelope) => { sent.push(JSON.stringify(envelope)); return {}; },
      flush: async () => true,
    }),
  });
  try {
    Sentry.withIsolationScope((scope) => {
      // The HTTP integration supplies this metadata before RequestData prepares the event.
      scope.setSDKProcessingMetadata({ normalizedRequest: {
        url: 'https://example.invalid/v2/you/search/sources', method: 'POST',
        headers: { authorization: `Bearer ${KEY}`, 'content-type': 'application/json' },
      } });
      Sentry.captureException(new Error('invented search failure'));
    });
    await Sentry.flush(2000);
    const serialized = sent.join('\n');
    assert.ok(serialized.includes('invented search failure'), 'the error reaches the transport');
    assert.ok(serialized.includes('/v2/you/search/sources'), 'RequestData attaches the route');
    assert.equal(serialized.includes(KEY), false, 'RequestData attached the bearer credential');
  } finally {
    await Sentry.close(2000);
  }
});

test('end to end: failing sign-in and search requests reach Sentry without credentials, questions, titles or bodies', async () => {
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

    const question = 'invented private search question';
    const title = 'invented private document title';
    const accessToken = h.asUser('11111111-1111-4111-8111-111111111111');
    h.setAgent({ 'POST /search/sources': () => ({ status: 200, body: { sources: [{ kind: 'item', id: 'fixture-source', snippet: title }] } }) });
    const resSearch = await h.request('POST', '/v2/you/search/sources', {
      query: question, clientSearchId: '00000000-0000-4000-8000-000000000801',
    }, { Authorization: `Bearer ${accessToken}` });
    assert.equal(resSearch.status, 500, 'the unconfigured You store fails unexpectedly');
    await Sentry.flush(2000);
    const searchReports = sent.filter((envelope) => envelope.includes('you.search.sources'));
    assert.ok(searchReports.length > 0, 'the search failure reaches the actual transport');
    const serialized = sent.join('\n');
    for (const [label, hidden] of [['question', question], ['title', title], ['secret', SECRET], ['account key', KEY], ['access token', accessToken]] as const) {
      assert.equal(serialized.includes(hidden), false, `the ${label} left in a Sentry envelope`);
    }
    assert.ok(serialized.includes('/v2/you/search/sources'), 'the route is retained');
    const searchRequests = searchReports.flatMap((envelope) => (JSON.parse(envelope) as [unknown, Array<[unknown, { request?: Record<string, unknown> }]>])[1])
      .map(([, payload]) => payload?.request).filter((request) => request !== undefined);
    assert.ok(searchRequests.length > 0);
    for (const request of searchRequests) assert.equal('data' in request!, false);
  } finally {
    await h.close();
    await Sentry.close(2000);
  }
});
