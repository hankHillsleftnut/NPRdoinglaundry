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
