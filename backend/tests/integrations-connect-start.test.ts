/**
 * The legacy OAuth start (`POST /integrations/:providerId/connect/start`), which the iOS sources screens
 * still call. Gmail rides the combined Google grant, so this route must leave `gmail.readonly` off the
 * consent screen for a user the Gmail switch does not cover (SOURCE_CONNECT_GMAIL / _USERS).
 */
import assert from 'node:assert/strict';
import type { AddressInfo } from 'node:net';
import test, { after, before, mock } from 'node:test';
import express from 'express';
import { config } from '../src/utils/config.js';

// Providers snapshot config at module load; use invented credentials before loading the route.
Object.assign(config.integrations, { googleClientId: 'test-google-client', googleClientSecret: 'test-google-secret' });
const { integrationsRouter } = require('../src/routes/integrations.js') as typeof import('../src/routes/integrations.js');
const { supabaseAdmin } = require('../src/utils/supabase.js') as typeof import('../src/utils/supabase.js');

const LISTED = '6f1c2d3e-0000-4000-8000-00000000000a';
const OTHER = '6f1c2d3e-0000-4000-8000-00000000000b';
const saved = { on: process.env.SOURCE_CONNECT_GMAIL, users: process.env.SOURCE_CONNECT_GMAIL_USERS };
let inserted: Array<Record<string, unknown>> = [];

before(() => {
  mock.method(supabaseAdmin, 'from', (table: string) => {
    assert.equal(table, 'integration_oauth_states');
    return { insert: async (row: Record<string, unknown>) => { inserted.push(row); return { error: null }; } };
  });
});
after(() => {
  mock.restoreAll();
  for (const [name, value] of [['SOURCE_CONNECT_GMAIL', saved.on], ['SOURCE_CONNECT_GMAIL_USERS', saved.users]] as const) {
    if (value === undefined) delete process.env[name]; else process.env[name] = value;
  }
});

async function start(user: string, providerId: string) {
  const app = express();
  app.use((req, _res, next) => { (req as unknown as { user: { id: string } }).user = { id: user }; next(); });
  app.use('/integrations', integrationsRouter);
  const server = app.listen(0, '127.0.0.1');
  await new Promise<void>((resolve) => server.once('listening', () => resolve()));
  try {
    const { port } = server.address() as AddressInfo;
    const res = await fetch(`http://127.0.0.1:${port}/integrations/${providerId}/connect/start`, { method: 'POST' });
    return { status: res.status, body: await res.json() as { success: boolean; error?: string; data?: { authorizationUrl: string } } };
  } finally {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
}

async function scopeFor(user: string, providerId = 'google_calendar'): Promise<string> {
  const { status, body } = await start(user, providerId);
  assert.equal(status, 200);
  assert.equal(body.success, true);
  return new URL(body.data!.authorizationUrl).searchParams.get('scope')!;
}

test('legacy start: an unlisted user is not asked for Gmail; the other Google permissions stay', async () => {
  inserted = [];
  delete process.env.SOURCE_CONNECT_GMAIL;
  process.env.SOURCE_CONNECT_GMAIL_USERS = LISTED;
  for (const providerId of ['google_calendar', 'google_docs']) {
    const scope = await scopeFor(OTHER, providerId);
    assert.ok(!scope.includes('gmail'), `${providerId}: no Gmail permission`);
    for (const kept of ['calendar.readonly', 'drive.readonly', 'documents.readonly', 'youtube.readonly', 'openid', 'email']) assert.ok(scope.includes(kept), `${providerId}: ${kept}`);
  }
  assert.equal(inserted.length, 2);
  assert.ok(inserted.every((row) => row.user_id === OTHER));
});

test('legacy start: an unlisted user asking for Gmail by name is refused and nothing is saved', async () => {
  inserted = [];
  delete process.env.SOURCE_CONNECT_GMAIL;
  process.env.SOURCE_CONNECT_GMAIL_USERS = LISTED;
  const { status, body } = await start(OTHER, 'gmail');
  assert.equal(status, 400);
  assert.equal(body.error, 'gmail is not available');
  assert.equal(inserted.length, 0);
  assert.ok((await scopeFor(LISTED, 'gmail')).includes('gmail.readonly'), 'the listed user can still start Gmail');
});

test('legacy start: a listed user (any case) is asked for Gmail', async () => {
  delete process.env.SOURCE_CONNECT_GMAIL;
  process.env.SOURCE_CONNECT_GMAIL_USERS = ` someone-else, ${LISTED.toUpperCase()} `;
  assert.ok((await scopeFor(LISTED)).includes('gmail.readonly'));
});

test('legacy start: SOURCE_CONNECT_GMAIL=true asks everyone for Gmail', async () => {
  process.env.SOURCE_CONNECT_GMAIL = 'true';
  process.env.SOURCE_CONNECT_GMAIL_USERS = '';
  assert.ok((await scopeFor(OTHER)).includes('gmail.readonly'));
});
