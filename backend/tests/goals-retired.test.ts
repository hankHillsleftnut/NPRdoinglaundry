import assert from 'node:assert/strict';
import test from 'node:test';
import { startHarness } from './support/harness.js';

// TestFlight audit M3 (3 Dec): the old goal routes that called OpenAI with no per-user cap answer 410, as /claude
// and /speech do. A signed-in member gets the retired body; nothing reaches a model.
test('the old goal model routes are retired: 410 with the retired body, for a signed-in member', async () => {
  const { RETIRED_BODY } = await import('../src/routes/auth.js');
  const h = await startHarness();
  try {
    const token = h.asUser('44444444-4444-4444-8444-444444444444');
    for (const path of ['/goals/extract', '/goals/extract-and-save', '/goals/synthesize']) {
      const res = await h.request('POST', path, { text: 'i want to run a marathon' }, { Authorization: `Bearer ${token}` });
      assert.equal(res.status, 410, path);
      assert.deepEqual(res.body, RETIRED_BODY, path);
    }
  } finally {
    await h.close();
  }
});
