/**
 * Security sweep 15 Nov, P1 and P6. A bug report (a Sentry event, transaction or span) keeps an allow-list
 * of request fields and span attributes, on every route: no request body, cookies, query string or auth
 * header ever leaves. f064 (a sign-in door's body: identity token, nonce, refresh token) and f244 (an invite
 * code in a path) still hold.
 *
 * The end-to-end tests run Sentry with the server's own options against the real app over a real socket,
 * and read back every byte Sentry would send. Every secret here is made of repeated words, never a key.
 */
import assert from 'node:assert/strict';
import test from 'node:test';
import * as Sentry from '@sentry/node';
import { isSignInPath, keptBreadcrumb, keptRequest, scrubEvent, scrubSpan, sentryOptions, withoutQuery, withoutSignInBody } from '../src/services/telemetry.js';

const IDENTITY_TOKEN = 'invented-identity-'.repeat(3) + 'token';
const RAW_NONCE = 'invented-nonce-'.repeat(2) + 'word';
const AUTH_CODE = 'invented-auth-code-word';
const REFRESH = 'invented-refresh-'.repeat(3) + 'token';
const ENTRY_TEXT = 'I told Priya about the move to Lisbon and cried after';
const BEARER = 'Bearer invented-bearer-word';
// Kept up here: Sentry attaches a few source lines around a stack frame, and a literal next to the request
// would be read back from the test's own source, not from the request.
const COOKIE = 'session=' + 'invented-cookie-word';
const QUERY = '?draft=' + 'invented-draft-word';

test('keptRequest keeps only the method, the URL without its query, and the allowed headers', () => {
  const kept = keptRequest({
    method: 'POST',
    url: 'https://api.example/v2/entries?draft=secret-draft#frag',
    data: JSON.stringify({ text: ENTRY_TEXT }),
    cookies: { session: 'cookie-word' },
    query_string: 'draft=secret-draft',
    env: { REMOTE_ADDR: '10.0.0.1' },
    headers: { Authorization: BEARER, Cookie: 'session=cookie-word', Referer: 'https://x/?q=1', 'X-Time-Zone': 'Europe/Lisbon', 'Content-Type': 'application/json', 'user-agent': 'Retrospect/1', 'X-App-Version': '1.0' },
  });
  assert.deepEqual(kept, {
    method: 'POST',
    url: 'https://api.example/v2/entries',
    headers: { 'Content-Type': 'application/json', 'user-agent': 'Retrospect/1', 'X-App-Version': '1.0' },
  });
});

test('an unknown request field is dropped, not passed through (allow-list, not block-list)', () => {
  const kept = keptRequest({ method: 'GET', url: '/v2/ping', someFutureField: 'personal words', body: ENTRY_TEXT });
  assert.deepEqual(kept, { method: 'GET', url: '/v2/ping' });
});

test('a span keeps allowed attributes only; query attributes, statements, peer IPs and headers never leave', () => {
  const span = scrubSpan({
    op: 'http.client',
    description: 'GET https://db.example/rest/v1/entity_aliases?alias=eq.Priya',
    data: {
      'http.method': 'GET', 'http.response.status_code': 200, 'sentry.op': 'http.client',
      'url.full': 'https://db.example/rest/v1/entity_aliases?alias=eq.Priya', 'url.query': '?alias=eq.Priya', 'http.query': 'alias=eq.Priya',
      'net.peer.ip': '10.0.0.9', 'http.request.header.authorization': BEARER, 'some.new.attribute': 'personal words',
    },
  });
  assert.equal(span.description, 'GET https://db.example/rest/v1/entity_aliases');
  assert.deepEqual(span.data, {
    'http.method': 'GET', 'http.response.status_code': 200, 'sentry.op': 'http.client', 'url.full': 'https://db.example/rest/v1/entity_aliases',
  });
  assert.equal(JSON.stringify(span).includes('Priya'), false);
});

test('a database span loses its query text: the name becomes the operation', () => {
  const span = scrubSpan({
    op: 'db', description: "SELECT * FROM entity_aliases WHERE alias = 'Priya'",
    data: { 'db.system': 'postgresql', 'db.operation': 'SELECT', 'db.statement': "SELECT * FROM entity_aliases WHERE alias = 'Priya'" },
  });
  assert.equal(span.description, 'db SELECT');
  assert.deepEqual(span.data, { 'db.system': 'postgresql', 'db.operation': 'SELECT' });
  assert.equal(scrubSpan({ op: 'db.query', description: 'select 1' }).description, 'db');
});

test('an event: request, transaction, spans, trace and breadcrumbs all go through the allow-list', () => {
  const event = scrubEvent({
    transaction: 'POST /v2/entries?draft=1',
    request: { method: 'POST', url: '/v2/entries', data: { text: ENTRY_TEXT }, headers: { authorization: BEARER } },
    spans: [{ description: 'POST /v2/entries', data: { 'http.query': 'q=Priya' } }],
    contexts: { trace: { data: { 'url.query': '?q=Priya', 'url.path': '/v2/entries' } } },
    breadcrumbs: [{ category: 'http', message: 'fetch', data: { url: 'https://x/a?q=Priya', 'http.query': 'q=Priya', body: ENTRY_TEXT } },
      { category: 'console', message: `searching for ${ENTRY_TEXT}` }],
  });
  const all = JSON.stringify(event);
  for (const word of [ENTRY_TEXT, BEARER, 'Priya', 'draft']) assert.equal(all.includes(word), false, word);
  assert.deepEqual(event.request, { method: 'POST', url: '/v2/entries' });
  assert.deepEqual(event.breadcrumbs?.[0]?.data, { url: 'https://x/a' });
  assert.equal(event.breadcrumbs?.length, 1, 'the console breadcrumb is dropped whole');
});

test('withoutQuery also scrubs an invite code (f244 holds through the new path)', () => {
  assert.equal(withoutQuery('/I/7KQ2M9XD?ref=x'), '/I/:code');
  assert.equal(withoutQuery('/v2/ping'), '/v2/ping');
  assert.equal(withoutQuery(3), 3);
});

// P6: f064's behaviour survives in the final file.
test('f064: sign-in paths are still recognised and their bodies still stripped', () => {
  for (const url of ['/v2/auth/apple', '/v2/auth/google', '/v2/auth/refresh', '/v2/auth/signout', '/v2/auth/test', '/auth/signin', 'https://h/v2/auth/apple?x=1', '/V2/Auth/Apple']) {
    assert.equal(isSignInPath(url), true, url);
  }
  for (const url of ['/v2/entries', '/v2/authors', '/authentic', undefined, '']) assert.equal(isSignInPath(url), false, String(url));
  const signIn = withoutSignInBody({ request: { url: '/v2/auth/apple', method: 'POST', data: { identityToken: IDENTITY_TOKEN }, cookies: { a: 'b' }, query_string: 'x=1' } });
  assert.deepEqual(signIn.request, { url: '/v2/auth/apple', method: 'POST' });
});

test('f064: sentryOptions never reads an incoming body and scrubs every event, transaction and span', () => {
  const options = sentryOptions({ SENTRY_DSN: 'https://public@sentry.invalid/1' });
  assert.equal(options.sendDefaultPii, false);
  assert.ok(options.beforeSend && options.beforeSendTransaction && options.beforeSendSpan);
  const defaults = ['Console', 'Http', 'RequestData', 'OnUncaughtException'].map((name) => ({ name, setupOnce() {} }));
  const names = (options.integrations as (d: typeof defaults) => { name: string }[])(defaults).map((i) => i.name);
  assert.ok(names.includes('Http'), 'the HTTP integration is configured by the server');
  assert.ok(names.includes('RequestData'), 'the request-data integration is configured by the server');
  assert.equal(names.includes('Console'), false, 'no console breadcrumbs are made (f286)');
  assert.equal(names.filter((n) => n === 'Http').length, 1, 'one HTTP integration, the configured one');
  assert.ok(names.includes('OnUncaughtException'), 'the other defaults stay');
  const event = options.beforeSend!({ type: undefined, request: { url: '/v2/auth/refresh', method: 'POST', data: JSON.stringify({ refreshToken: REFRESH }) } }, {}) as { request?: unknown };
  assert.deepEqual(event.request, { url: '/v2/auth/refresh', method: 'POST' });
});

/** Runs Sentry exactly as the server does, with a transport that keeps every envelope. */
async function withSentry(run: (sent: string[]) => Promise<void>): Promise<void> {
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
  try {
    await run(sent);
  } finally {
    await Sentry.close(2000);
  }
}

/** Every request object in every item Sentry would send. */
function requestsIn(sent: string[]): Record<string, unknown>[] {
  return sent.flatMap((envelope) => (JSON.parse(envelope) as [unknown, Array<[unknown, { request?: Record<string, unknown> }]>])[1])
    .map(([, payload]) => payload?.request).filter((request): request is Record<string, unknown> => request !== undefined);
}

test('end to end: a sign-in that fails unexpectedly reports the bug without the identity token, nonce or code (f064)', async () => {
  await withSentry(async (sent) => {
    const { startHarness } = await import('./support/harness.js');
    const h = await startHarness({ verifyApple: async () => { throw new Error('the key fetch broke today'); } });
    try {
      const res = await h.request('POST', '/v2/auth/apple', { identityToken: IDENTITY_TOKEN, rawNonce: RAW_NONCE, authorizationCode: AUTH_CODE });
      assert.equal(res.status, 500, 'an unexpected failure, which is what gets reported');
      await Sentry.flush(2000);
      const all = sent.join('\n');
      assert.ok(all.includes('the key fetch broke today'), 'the bug itself was reported');
      for (const secret of [IDENTITY_TOKEN, RAW_NONCE, AUTH_CODE]) assert.equal(all.includes(secret), false, 'a sign-in secret left in a Sentry event');
      const requests = requestsIn(sent);
      assert.ok(requests.length > 0, 'the report says which request it was');
      for (const request of requests) assert.equal('data' in request, false, 'no request body for a sign-in door');
    } finally {
      await h.close();
    }
  });
});

test('end to end: a 5xx on /v2/entries reports the bug without the entry text, the bearer token or a query (P1)', async () => {
  await withSentry(async (sent) => {
    const { startHarness } = await import('./support/harness.js');
    const h = await startHarness({
      entries: new Proxy({}, { get: () => async () => { throw new Error('the entries table is slow today'); } }) as never,
    });
    try {
      const token = h.asUser('55555555-5555-4555-8555-555555555555');
      const clientEntryId = '66666666-6666-4666-8666-666666666666';
      const res = await h.request('POST', `/v2/entries${QUERY}`, { text: ENTRY_TEXT, kind: 'typed', clientEntryId, createdAt: new Date(h.clock.now).toISOString() },
        { Authorization: `Bearer ${token}`, 'Idempotency-Key': clientEntryId, Cookie: COOKIE });
      assert.equal(res.status, 500);
      await Sentry.flush(2000);
      const all = sent.join('\n');
      assert.ok(all.includes('the entries table is slow today'), 'the bug itself was reported');
      for (const secret of [ENTRY_TEXT, token, 'invented-cookie-word', 'invented-draft-word']) assert.equal(all.includes(secret), false, `left in a Sentry event: ${secret.slice(0, 8)}`);
      const requests = requestsIn(sent);
      assert.ok(requests.length > 0, 'the report says which request it was');
      for (const request of requests) {
        assert.deepEqual(Object.keys(request).filter((k) => !['method', 'url', 'headers'].includes(k)), [], 'only allow-listed request fields');
      }
    } finally {
      await h.close();
    }
  });
});

test('f286: breadcrumbs keep outgoing requests only; a console line, or any other category, is dropped whole', () => {
  assert.equal(keptBreadcrumb({ category: 'console', message: ENTRY_TEXT }), null);
  assert.equal(keptBreadcrumb({ message: ENTRY_TEXT }), null);
  assert.equal(keptBreadcrumb({ category: 'ui.click', message: ENTRY_TEXT }), null);
  assert.deepEqual(keptBreadcrumb({ category: 'http', message: 'GET /i/7KQ2M9XD?x=1', data: { url: '/a?q=1', body: ENTRY_TEXT } }),
    { category: 'http', message: 'GET /i/:code', data: { url: '/a' } });
});

// The review's probe (f286): a string logged to the console, then any captured error.
test('end to end: a console line before an error never reaches Sentry (f286)', async () => {
  const logged = 'invented-console-' + 'word';
  await withSentry(async (sent) => {
    // Not silenced: replacing console.* would also remove Sentry's hook, and the probe would prove nothing.
    console.log('[social-research] searching for', logged);
    console.warn(`[probe] ${logged}`);
    Sentry.captureException(new Error('the probe broke today'));
    await Sentry.flush(2000);
    const all = sent.join('\n');
    assert.ok(all.includes('the probe broke today'), 'the error was reported');
    assert.equal(all.includes(logged), false, 'a console line reached Sentry');
  });
});

// Review of #402: `extra` is whatever a captureException caller passes, so it is allow-listed too, and `user` never goes.
test('extra keeps only the named labels, numbers and booleans; user is dropped', async () => {
  const { scrubEvent } = await import('../src/services/telemetry.js');
  const event = scrubEvent({
    extra: { job: 'account.delete.sweep', door: 'entries', path: '/i/abcdefgh2345', method: 'POST', count: 3, ok: false, body: { text: 'my private words' }, text: 'my private words' },
    user: { id: 'u1', email: 'a@b.c' },
  } as { extra?: Record<string, unknown>; user?: unknown });
  assert.deepEqual(Object.keys(event.extra ?? {}).sort(), ['count', 'door', 'job', 'method', 'ok', 'path']);
  assert.equal(JSON.stringify(event).includes('private words'), false);
  assert.equal('user' in event, false);
});
