import assert from 'node:assert/strict';
import test from 'node:test';
import { extensionOf, FILE_SOURCES, importState, storagePath } from '../src/imports/map.js';

test('every stored status maps to safe progress words', () => {
  for (const [status, expected] of Object.entries({ awaiting_upload: 'waiting', uploaded: 'reading', queued: 'reading', processing: 'reading', completed: 'read', failed: 'failed', deleted: 'unknown', future: 'unknown' })) assert.equal(importState(status), expected);
});

test('only catalogue file providers and youtube accept archives', () => {
  assert.deepEqual([...FILE_SOURCES].sort(), ['chatgpt', 'claude', 'grok', 'netflix', 'youtube']);
});

test('closed extensions and storage paths cannot escape the caller prefix', () => {
  const user = '11111111-1111-4111-8111-111111111111';
  const id = '22222222-2222-4222-8222-222222222222';
  for (const ext of ['zip', 'json', 'html', 'csv', 'txt']) {
    assert.equal(extensionOf(`SENTINEL.${ext.toUpperCase()}`), `.${ext}`);
    assert.equal(storagePath(user, 'youtube', id, extensionOf(`../../private.${ext}`)), `${user}/youtube/${id}.${ext}`);
  }
  for (const name of ['export.exe', 'zip', 'export.zip.exe', 'export.zip/else', 'export.']) assert.throws(() => extensionOf(name));
  for (const args of [[user, '../outside', id, '.zip'], ['../outside', 'youtube', id, '.zip'], [user, 'youtube', '../outside', '.zip'], [user, 'youtube', id, '/../outside']]) assert.throws(() => storagePath(args[0]!, args[1]!, args[2]!, args[3]!));
});
