import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import type { AddressInfo } from 'node:net';
import { join } from 'node:path';
import test from 'node:test';
import express from 'express';
import { mountAdmin } from '../src/routes/admin-mount.js';

/** "Where people stop" and "What people told us": one page at /dashboard/feedback. */
const PUBLIC_DIR = join(__dirname, '..', 'src', 'public');

async function statusOf(secret: string | null, path: string): Promise<{ status: number; text: string }> {
  const app = express();
  const warn = console.warn;
  console.warn = () => undefined;
  try {
    mountAdmin(app, { secret, publicDir: PUBLIC_DIR });
  } finally {
    console.warn = warn;
  }
  const server = app.listen(0, '127.0.0.1');
  await new Promise<void>((resolve) => server.once('listening', () => resolve()));
  try {
    const res = await fetch(`http://127.0.0.1:${(server.address() as AddressInfo).port}${path}`);
    return { status: res.status, text: await res.text() };
  } finally {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
}

test('the feedback page is there only when an admin secret is set', async () => {
  assert.equal((await statusOf(null, '/dashboard/feedback')).status, 404);
  assert.equal((await statusOf(null, '/public/feedback.html')).status, 404, 'nor as a plain file');
  const page = await statusOf('admin-secret-for-tests', '/dashboard/feedback');
  assert.equal(page.status, 200);
  assert.match(page.text, /<title>Where people stop<\/title>/);
  assert.doesNotMatch(page.text, /admin-secret-for-tests/, 'the page never carries the secret');
});

test('the feedback page writes values as text, loads nothing from elsewhere, and names every step and page', async () => {
  const html = readFileSync(join(PUBLIC_DIR, 'feedback.html'), 'utf8');
  assert.doesNotMatch(html, /innerHTML|outerHTML|insertAdjacentHTML|document\.write/);
  assert.doesNotMatch(html, /<script[^>]+src=|<link[^>]+href=|https?:\/\//, 'no outside scripts, styles or addresses');
  assert.doesNotMatch(html, /\u2014/, 'no em dashes');
  for (const step of ['joined', 'answered', 'connected', 'finished', 'wrote', 'next_day', 'next_week']) {
    assert.match(html, new RegExp(`\\b${step}: \\[`), `${step} has a plain name`);
  }
  const { DIAGNOSTIC_SCREENS } = await import('../src/diagnostics/lists.js');
  for (const screen of DIAGNOSTIC_SCREENS) {
    assert.ok(html.includes(`${screen}: '`) || html.includes(`'${screen}': '`), `${screen} has a plain name`);
  }
});
