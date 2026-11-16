/**
 * Third review, L5: an invite code is the secret itself and travels in the URL path, so nothing Sentry is sent
 * keeps it: `/i/<code>` and `/public/invites/<code>` become the route's `:code`.
 */
import assert from 'node:assert/strict';
import test from 'node:test';
import { scrubEvent, scrubInviteCodes, scrubSpan } from '../src/services/telemetry.js';

const CODE = '7KQ2M9XD4RTAB';

test('invite paths lose their code; other paths are left alone', () => {
  assert.equal(scrubInviteCodes(`GET /i/${CODE}`), 'GET /i/:code');
  assert.equal(scrubInviteCodes(`https://retrospect-api.onrender.com/i/${CODE}?ref=x`), 'https://retrospect-api.onrender.com/i/:code');
  assert.equal(scrubInviteCodes(`/public/invites/7KQ2-M9XD`), '/public/invites/:code');
  assert.equal(scrubInviteCodes('/v2/invites/mine'), '/v2/invites/mine');
  assert.equal(scrubInviteCodes('/v2/invites/redeem'), '/v2/invites/redeem');
  assert.equal(scrubInviteCodes('/i/:code'), '/i/:code');
  assert.equal(scrubInviteCodes(42), 42);
});

test('a transaction, its spans, its trace and its breadcrumbs keep no code', () => {
  const event = scrubEvent({
    transaction: `GET /i/${CODE}`,
    request: { url: `https://api.example/public/invites/${CODE}?a=b`, query_string: 'a=b' },
    spans: [{ description: `GET /i/${CODE}`, data: { 'url.full': `https://api.example/i/${CODE}`, 'http.target': `/i/${CODE}`, 'http.status_code': 200 } }],
    contexts: { trace: { data: { 'url.path': `/public/invites/${CODE}` } } },
    breadcrumbs: [{ message: `GET /i/${CODE}`, data: { url: `/i/${CODE}` } }],
  });
  assert.equal(JSON.stringify(event).includes(CODE), false);
  assert.equal(event.request?.query_string, undefined);
  assert.equal(event.spans?.[0]?.data?.['http.status_code'], 200);
  assert.equal(scrubSpan({ description: `GET /i/${CODE}`, data: {} }).description, 'GET /i/:code');
});

test('f244: the scrub is case-insensitive, like the Express router', () => {
  assert.equal(scrubInviteCodes(`GET /I/${CODE}`), 'GET /I/:code');
  assert.equal(scrubInviteCodes(`https://api.example/Public/INVITES/${CODE}?x=1`), 'https://api.example/Public/INVITES/:code');
  assert.equal(scrubInviteCodes('/V2/Invites/mine'), '/V2/Invites/mine');
});

test('f244: extra, tags and request headers keep no code (the error handler puts the raw path in extra)', () => {
  const event = scrubEvent({
    extra: { path: `/I/${CODE}`, method: 'GET', nested: { url: `/i/${CODE}`, list: [`/public/invites/${CODE}`, 3] }, count: 2 },
    tags: { route: `/I/${CODE}`, env: 'prod' },
    request: { headers: { referer: `https://retrospect.app/i/${CODE}`, 'user-agent': 'x' } },
  });
  assert.equal(JSON.stringify(event).includes(CODE), false);
  assert.equal(event.extra?.method, 'GET');
  assert.equal(event.extra?.count, 2);
  assert.equal(event.tags?.env, 'prod');
  assert.equal(event.request?.headers?.['user-agent'], 'x');
});
