import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import test from 'node:test';

test('the offline bootstrap clears inherited test sign-in settings before imports without exposing them in failures', () => {
  const inherited = 'fabricated-bootstrap-'.repeat(3);
  const bootstrap = pathToFileURL(resolve('tests/support/env.ts')).href;
  const child = spawnSync(process.execPath, ['--experimental-strip-types', '--input-type=module', '-e', `
    import assert from 'node:assert/strict';
    await import(${JSON.stringify(bootstrap)});
    try { assert.equal(process.env.TEST_SIGNIN_SECRET, null); }
    catch (error) { console.log(JSON.stringify(error)); console.error(String(error)); }
    assert.equal(process.env.TEST_SIGNIN_SECRET === '', true, 'test secret was not cleared');
    assert.equal(process.env.TEST_SIGNIN_KEYS, '');
    assert.equal(process.env.JOURNAL_TITLES_ENABLED, 'false');
    assert.equal(process.env.RETROSPECT_ENV, 'test');
  `], {
    encoding: 'utf8',
    env: { NODE_ENV: 'test', RETROSPECT_ENV: 'production', TEST_SIGNIN_SECRET: inherited, TEST_SIGNIN_KEYS: 'inherited-account', JOURNAL_TITLES_ENABLED: 'true' },
  });
  assert.equal((child.stdout + child.stderr).includes(inherited), false, 'inherited secret appeared in a serialized failure or log');
  assert.equal(child.status, 0, 'bootstrap did not isolate the fabricated inherited settings');
});
