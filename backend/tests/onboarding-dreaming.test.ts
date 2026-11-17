/**
 * Change 48 (F260): GET /v2/onboarding/dreaming, the getting-ready page's thinking-aloud lines from the
 * brain's first read. The door suite proves auth, the gate, validation and the limit; the rest proves the
 * shape check drops anything the app must never show, and that no line reaches the log.
 */
import assert from 'node:assert/strict';
import test from 'node:test';
import { doorSuite } from './support/door-suite.js';
import { startHarness } from './support/harness.js';
import { mapDreaming, shownLine, DreamingResponse } from '../src/onboarding/dreaming.js';

const USER = '11111111-1111-4111-8111-111111111111';
const brain = { lines: [{ id: 'a1b2c3d4e5f60718', text: "reading tuesday's calendar… a lot of one-on-ones.", source: 'calendar' }], sources: ['calendar'], reading: true };

doorSuite({
  method: 'GET', path: '/v2/onboarding/dreaming', bucket: 'read',
  invalid: { query: '?userId=x' },
  agent: { route: `GET /onboarding/dreaming/${USER}`, ok: () => ({ status: 200, body: brain }) },
  expect: () => ({ lines: [{ id: 'a1b2c3d4e5f60718', text: "reading tuesday's calendar… a lot of one-on-ones." }], sources: ['calendar'], reading: true }),
});

test('the shape check: lowercase, short, one line, no shout, no address, no markup', () => {
  const id = 'a1b2c3d4e5f60718';
  assert.deepEqual(shownLine({ id, text: 'most of it happens before noon.' }), { id, text: 'most of it happens before noon.' });
  for (const text of ['Most of it happens before noon.', 'most of it happens before noon!', 'email nadia@example.com', 'a\nb', 'see https://x.example', '<b>hi</b>', 'x'.repeat(73), '', '   ', 'party 🎉']) {
    assert.equal(shownLine({ id, text }), null, text);
  }
  assert.equal(shownLine({ id: 'not hex', text: 'fine.' }), null);
  assert.equal(shownLine('fine.'), null);
});

test('the brain\'s answer is mapped to the contract; bad lines and repeats are dropped and counted; unknown sources dropped', () => {
  const id = 'a1b2c3d4e5f60718';
  const r = mapDreaming({ lines: [{ id, text: 'fine.' }, { id, text: 'again.' }, { id: 'ffffffffffffffff', text: 'LOUD!' }], sources: ['calendar', 'mail', 'spotify', 'mail'], reading: 'yes' });
  assert.deepEqual(r.body, { lines: [{ id, text: 'fine.' }], sources: ['calendar', 'mail'], reading: false });
  assert.equal(r.dropped, 2);
  assert.ok(DreamingResponse.safeParse(r.body).success);
  assert.deepEqual(mapDreaming({}).body, { lines: [], sources: [], reading: false });
});

test('no line reaches the log; the count does', async () => {
  const h = await startHarness({ agentRoutes: { [`GET /onboarding/dreaming/${USER}`]: () => ({ status: 200, body: brain }) } });
  try {
    const token = h.asUser(USER);
    const res = await h.request('GET', '/v2/onboarding/dreaming', undefined, { Authorization: `Bearer ${token}` });
    assert.equal(res.status, 200);
    const all = h.logLines.join('\n');
    assert.ok(all.includes('onboarding.dreaming'), 'the door logged');
    assert.ok(!all.includes('one-on-ones'), 'a line was logged');
  } finally {
    await h.close();
  }
});
