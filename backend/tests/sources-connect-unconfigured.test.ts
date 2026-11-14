import assert from 'node:assert/strict';
import test from 'node:test';
import { config } from '../src/utils/config.js';

// A separate test process keeps the provider's module-load config snapshot unconfigured.
Object.assign(config.integrations, { googleClientId: '', googleClientSecret: '', spotifyClientId: '', spotifyClientSecret: '' });
const { startHarness } = require('./support/harness.js') as typeof import('./support/harness.js');
const { connectSource } = require('../src/sources/connect.js') as typeof import('../src/sources/connect.js');

test('missing Google credentials return upstream_unavailable without saving or readiness text', async () => {
  let saves = 0;
  const h = await startHarness({ sources: {
    connections: async () => [],
    markConnected: async () => { assert.fail('connect must not mark connections'); },
    jobByKey: async () => { assert.fail('connect must not read jobs'); },
  }, oauthStates: { save: async () => { saves++; } } });
  try {
    const res = await h.request('POST', '/v2/sources/google_calendar/connect', {}, {
      Authorization: `Bearer ${h.asUser('11111111-1111-4111-8111-111111111111')}`,
    });
    assert.equal(res.status, 502);
    assert.equal((res.body as { error: { code: string } }).error.code, 'upstream_unavailable');
    assert.doesNotMatch(JSON.stringify([res.body, h.logLines]), /google|credentials|client_id|client_secret|configured/i);
    assert.equal(saves, 0);
  } finally { await h.close(); }
});

test('direct: missing credentials are sanitized before persistence', async () => {
  for (const id of ['google_calendar', 'google_docs']) {
    await assert.rejects(connectSource(id, 'test-user', Date.now(), {
      save: async () => { assert.fail('must not save state without credentials'); },
    }), { code: 'upstream_unavailable', message: "something's down on our side. try again soon." });
  }
});

test('a switched-on source without credentials is simply not offered (not_found, nothing saved)', async () => {
  process.env.SOURCE_CONNECT_SPOTIFY = 'true';
  try {
    await assert.rejects(connectSource('spotify', 'test-user', Date.now(), {
      save: async () => { assert.fail('must not save state for an unconfigured source'); },
    }), { code: 'not_found' });
  } finally { delete process.env.SOURCE_CONNECT_SPOTIFY; }
});
