/** Security pass 29 Dec: what a stranger can make us read, and which websites may call us. */
import assert from 'node:assert/strict';
import test from 'node:test';
import { startHarness } from './support/harness.js';

const big = (bytes: number) => ({ pad: 'x'.repeat(bytes) });

test('a stranger gets 256 KB; a signed-in phone can still send a big batch', async () => {
  const h = await startHarness();
  try {
    const over = await h.request('POST', '/public/waitlist', big(300_000));
    assert.equal(over.status, 413);
    assert.deepEqual(over.body, { success: false, error: 'Request too large' });
    // The bulk routes answer "sign in" to a stranger without reading what was sent.
    for (const path of ['/v2/sources/x/batches', '/content', '/integrations/healthkit/items']) {
      assert.equal((await h.request('POST', path, big(300_000))).status, 401, path);
    }
    const auth = { Authorization: `Bearer ${h.asUser('11111111-1111-4111-8111-111111111111')}` };
    // Read and refused for its shape, not its size.
    for (const path of ['/v2/sources/healthkit/batches', '/content', '/integrations/healthkit/items']) {
      const res = await h.request('POST', path, big(1_000_000), auth);
      assert.equal(res.status, 400, `${path}: ${JSON.stringify(res.body)}`);
    }
    assert.equal((await h.request('POST', '/v2/sources/healthkit/batches', big(11_000_000), auth)).status, 400);
    const v2 = await h.request('POST', '/v2/entries', big(300_000), auth);
    assert.equal(v2.status, 400, 'a /v2 door keeps its own envelope');
    // The longest entry, every character escaped, still fits.
    const longest = await h.request('POST', '/public/waitlist', { pad: '\u0001'.repeat(20_000) });
    assert.notEqual(longest.status, 413);
  } finally {
    await h.close();
  }
});

test('a body that is not JSON is the caller\'s mistake, not a server error', async () => {
  const h = await startHarness();
  try {
    const res = await fetch(`${h.url}/public/waitlist`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{nope' });
    assert.equal(res.status, 400);
    assert.deepEqual(await res.json(), { success: false, error: 'Invalid request' });
  } finally {
    await h.close();
  }
});

test('only our own website may read answers from a browser', async () => {
  const h = await startHarness();
  try {
    const ask = async (origin: string) => {
      const res = await fetch(`${h.url}/public/waitlist`, {
        method: 'OPTIONS', headers: { Origin: origin, 'Access-Control-Request-Method': 'POST', 'Access-Control-Request-Headers': 'content-type' },
      });
      return res.headers.get('access-control-allow-origin');
    };
    assert.equal(await ask('https://tryretrospect.vercel.app'), 'https://tryretrospect.vercel.app');
    assert.equal(await ask('https://somewhere-else.example'), null);
    assert.equal((await h.request('GET', '/health', undefined, { Origin: 'https://somewhere-else.example' })).headers.get('access-control-allow-origin'), null);
  } finally {
    await h.close();
  }
});
