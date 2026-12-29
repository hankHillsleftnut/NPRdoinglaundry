/**
 * The public pages Google's consent screen links to: served without auth, as HTML, with no script, and
 * the privacy page carries the Google Limited Use statement and says Gmail bodies are never read.
 */
import assert from 'node:assert/strict';
import type { AddressInfo } from 'node:net';
import test from 'node:test';
import express from 'express';
import { contactEmail, createSitePagesRouter, DEFAULT_CONTACT_EMAIL, SITE_CSP, verificationTag } from '../src/site/pages.js';

async function get(path: string) {
  const app = express();
  app.use(createSitePagesRouter());
  const server = app.listen(0);
  try {
    const { port } = server.address() as AddressInfo;
    const res = await fetch(`http://127.0.0.1:${port}${path}`);
    return { status: res.status, type: res.headers.get('content-type') ?? '', csp: res.headers.get('content-security-policy'), body: await res.text() };
  } finally {
    server.close();
  }
}

for (const path of ['/', '/privacy', '/terms']) {
  test(`${path} is a public HTML page with no script`, async () => {
    const res = await get(path);
    assert.equal(res.status, 200);
    assert.match(res.type, /text\/html/);
    assert.equal(res.csp, SITE_CSP);
    assert.doesNotMatch(res.body, /<script/i);
    assert.match(res.body, /href="\/privacy"/);
  });
}

test('the privacy page states Limited Use and that Gmail bodies are not read', async () => {
  const { body } = await get('/privacy');
  assert.match(body, /Limited Use requirements/);
  assert.match(body, /api-services-user-data-policy/);
  assert.match(body, /do not read full message bodies or attachments/);
  assert.match(body, /do not use it to train or improve AI/);
});

test('other paths are not served by the site router', async () => {
  assert.equal((await get('/nope')).status, 404);
});

test('the privacy page names every Google source the consent screen asks for, and the processors', async () => {
  const { body } = await get('/privacy');
  for (const word of ['Gmail', 'Google Calendar', 'Google Docs and Drive', 'YouTube', 'ElevenLabs', 'Sentry']) assert.match(body, new RegExp(word));
});

test('the contact address comes from SITE_CONTACT_EMAIL, else the default; junk falls back', () => {
  assert.equal(contactEmail({}), DEFAULT_CONTACT_EMAIL);
  assert.equal(contactEmail({ SITE_CONTACT_EMAIL: 'help@example.com' }), 'help@example.com');
  assert.equal(contactEmail({ SITE_CONTACT_EMAIL: '"><script>@x.y' }), DEFAULT_CONTACT_EMAIL);
});

test('the Search Console tag is written only for a token-shaped value', () => {
  assert.equal(verificationTag({}), '');
  assert.equal(verificationTag({ GOOGLE_SITE_VERIFICATION: 'abcDEF123_-xyz' }), '<meta name="google-site-verification" content="abcDEF123_-xyz">');
  assert.equal(verificationTag({ GOOGLE_SITE_VERIFICATION: '"><script>' }), '');
});

test('the home page carries the verification tag when it is set', async () => {
  process.env.GOOGLE_SITE_VERIFICATION = 'tok_123456789';
  try {
    assert.match((await get('/')).body, /<meta name="google-site-verification" content="tok_123456789">/);
    assert.doesNotMatch((await get('/privacy')).body, /google-site-verification/);
  } finally {
    delete process.env.GOOGLE_SITE_VERIFICATION;
  }
});

test('the privacy page names every AI company the app asks people to agree to, and what we keep about use', async () => {
  const { body } = await get('/privacy');
  // The app's list: Features/FirstRun/Privacy/PrivacyModel.swift, `providers`. A company added there is added here.
  for (const word of ['OpenAI', 'Anthropic', 'ElevenLabs', 'Perplexity', 'Supadata']) assert.match(body, new RegExp(word));
  assert.match(body, /Never what you wrote or said/);
  assert.match(body, /We never see your card/);
});

test('the terms carry what Apple asks of an app with subscriptions, and no page calls this a beta', async () => {
  const { body } = await get('/terms');
  for (const words of [/renews by itself/, /24 hours before/, /charged to your Apple Account/, /stdeula/, /988/]) assert.match(body, words);
  for (const path of ['/', '/privacy', '/terms']) assert.doesNotMatch((await get(path)).body, /\bbeta\b/i);
});
