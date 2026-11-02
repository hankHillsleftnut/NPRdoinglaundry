/**
 * BE.meta-sha: where `/v2/meta`'s commit stamp comes from. RENDER_GIT_COMMIT
 * wins (it is the deploy's truth), then the build-time file, then `unknown`;
 * a value that isn't a SHA or an instant is `unknown` too, so the stamp can't
 * carry anything else.
 */
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { builtAtOf, commitOf, readBuildInfo, UNKNOWN_BUILD } from '../src/doors/build-info.js';

const SHA = '7522a1583f0a4c2d9e6b1a7c8d3e5f4a2b1c0d9e';
const AT = '2026-10-21T07:40:00.000Z';

function withStamp(contents: string | null, run: (path: string) => void) {
  const dir = mkdtempSync(join(tmpdir(), 'build-info-'));
  try {
    const path = join(dir, 'build-info.json');
    if (contents !== null) writeFileSync(path, contents);
    run(path);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

test('RENDER_GIT_COMMIT is the commit; the file still says when it was built', () => {
  withStamp(JSON.stringify({ commit: SHA, builtAt: AT }), (path) => {
    assert.deepEqual(readBuildInfo({ RENDER_GIT_COMMIT: SHA }, path), { commit: SHA, builtAt: AT });
    assert.deepEqual(readBuildInfo({ RENDER_GIT_COMMIT: ` ${SHA.toUpperCase()} ` }, path), { commit: SHA, builtAt: AT }, 'trimmed and lowercased');
  });
  withStamp(JSON.stringify({ commit: SHA.slice(0, 7), builtAt: AT }), (path) => {
    assert.deepEqual(readBuildInfo({ RENDER_GIT_COMMIT: SHA }, path), { commit: SHA, builtAt: AT }, 'a short file SHA of the same commit still pairs');
  });
  withStamp(JSON.stringify({ commit: 'a'.repeat(40), builtAt: AT }), (path) => {
    assert.deepEqual(readBuildInfo({ RENDER_GIT_COMMIT: SHA }, path), { commit: SHA, builtAt: 'unknown' }, 'a file stamped for another commit does not lend its time');
  });
});

test('a file with no commit cannot vouch for the commit the variable names', () => {
  for (const noCommit of [{ builtAt: AT }, { commit: 'unknown', builtAt: AT }, { commit: 'main', builtAt: AT }]) {
    withStamp(JSON.stringify(noCommit), (path) => {
      assert.deepEqual(readBuildInfo({ RENDER_GIT_COMMIT: SHA }, path), { commit: SHA, builtAt: 'unknown' }, JSON.stringify(noCommit));
      assert.deepEqual(readBuildInfo({}, path), { commit: 'unknown', builtAt: AT }, 'without the variable the file is all there is, so its time stands');
    });
  }
});

test('without the variable the build-time file is the commit', () => {
  withStamp(JSON.stringify({ commit: SHA, builtAt: AT }), (path) => {
    assert.deepEqual(readBuildInfo({}, path), { commit: SHA, builtAt: AT });
  });
});

test('no variable and no file, or a file that does not read, is unknown and never a throw', () => {
  withStamp(null, (path) => {
    assert.deepEqual(readBuildInfo({}, path), UNKNOWN_BUILD);
    assert.deepEqual(readBuildInfo({ RENDER_GIT_COMMIT: '' }, path), UNKNOWN_BUILD);
  });
  withStamp('not json', (path) => assert.deepEqual(readBuildInfo({}, path), UNKNOWN_BUILD));
  withStamp('[]', (path) => assert.deepEqual(readBuildInfo({}, path), UNKNOWN_BUILD));
  withStamp('null', (path) => assert.deepEqual(readBuildInfo({}, path), UNKNOWN_BUILD));
  withStamp(JSON.stringify({ commit: 7, builtAt: true }), (path) => assert.deepEqual(readBuildInfo({}, path), UNKNOWN_BUILD));
});

test('only a hex SHA and a UTC instant pass; anything else is unknown', () => {
  assert.equal(commitOf(SHA), SHA);
  assert.equal(commitOf('7522a15'), '7522a15', 'a short SHA is still a SHA');
  for (const bad of ['', '7522a1', 'g'.repeat(40), 'a'.repeat(41), 'main', 'sk-live-abcdef0123', undefined, null, 42]) assert.equal(commitOf(bad), 'unknown', JSON.stringify(bad));
  assert.equal(builtAtOf(AT), AT);
  assert.equal(builtAtOf('2026-10-21T07:40:00Z'), '2026-10-21T07:40:00Z');
  for (const bad of ['', '2026-10-21', '2026-10-21T07:40:00+02:00', '2026-13-41T07:40:00.000Z', '2026-02-30T07:40:00.000Z', 'yesterday', undefined, 42]) assert.equal(builtAtOf(bad), 'unknown', JSON.stringify(bad));
});
