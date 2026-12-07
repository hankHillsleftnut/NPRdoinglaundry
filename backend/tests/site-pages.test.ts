/**
 * The public pages Google's consent screen links to: served without auth, as HTML, with no script, and
 * the privacy page carries the Google Limited Use statement and says Gmail bodies are never read.
 */
import assert from 'node:assert/strict';
import type { AddressInfo } from 'node:net';
import test from 'node:test';
import express from 'express';
import { createSitePagesRouter, SITE_CSP } from '../src/site/pages.js';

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
