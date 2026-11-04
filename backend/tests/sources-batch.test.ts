import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { brainKey, DeviceBatchIn, toBrainBatch } from '../src/sources/batch.js';

const fixture = JSON.parse(readFileSync(join(__dirname, '../../docs/team/contracts/fixtures/06/source.batch.request.json'), 'utf8'));
const USER = '11111111-1111-4111-8111-111111111111';

test('DeviceBatchIn accepts the fixture and refuses a client-sent userId, providerId or idempotencyKey', () => {
  assert.equal(DeviceBatchIn.safeParse(fixture).success, true);
  for (const extra of [{ userId: USER }, { providerId: 'healthkit' }, { idempotencyKey: 'abcdefgh' }, { collectionMode: 'native_ios' }]) {
    assert.equal(DeviceBatchIn.safeParse({ ...fixture, ...extra }).success, false, Object.keys(extra)[0]);
  }
  assert.equal(DeviceBatchIn.safeParse({ ...fixture, items: [{ ...fixture.items[0], userId: USER }] }).success, false, 'an item field the brain does not name');
  assert.equal(DeviceBatchIn.safeParse({ ...fixture, runType: 'replay' }).success, false);
  assert.equal(DeviceBatchIn.safeParse({ ...fixture, items: [] }).success, false);
  assert.equal(DeviceBatchIn.safeParse({ ...fixture, items: Array(101).fill(fixture.items[0]) }).success, false);
  assert.equal(DeviceBatchIn.safeParse({ ...fixture, items: [{ ...fixture.items[0], canonicalText: 'x'.repeat(30_001) }] }).success, false);
});

test('brainKey is v2:<key>:<16 hex>, stable across key order, and changes with the body', () => {
  const body = DeviceBatchIn.parse(fixture);
  const key = brainKey('abcdefgh-1', body);
  assert.match(key, /^v2:abcdefgh-1:[0-9a-f]{16}$/);
  const reordered = DeviceBatchIn.parse({ items: fixture.items.map((i: Record<string, unknown>) => Object.fromEntries(Object.entries(i).reverse())), cursorAfter: fixture.cursorAfter, cursorBefore: fixture.cursorBefore, runType: fixture.runType });
  assert.equal(brainKey('abcdefgh-1', reordered), key);
  const changed = DeviceBatchIn.parse({ ...fixture, items: [{ ...fixture.items[0], canonicalText: 'different' }] });
  assert.notEqual(brainKey('abcdefgh-1', changed), key);
  assert.equal(brainKey('abcdefgh-1', changed).slice(0, 14), key.slice(0, 14));
});

test('toBrainBatch names exactly the brain fields and never copies one the schema did not name', () => {
  const body = DeviceBatchIn.parse(fixture);
  const sent = toBrainBatch(USER, 'healthkit', 'abcdefgh-1', body);
  assert.deepEqual(Object.keys(sent).sort(), ['collectionMode', 'cursorAfter', 'cursorBefore', 'idempotencyKey', 'items', 'providerId', 'runType', 'userId']);
  assert.equal(sent.userId, USER);
  // A field smuggled past the type (a cast) is not forwarded.
  const smuggled = { ...body, userId: 'attacker', items: [{ ...body.items[0]!, extra: 'x' }] } as unknown as typeof body;
  const out = toBrainBatch(USER, 'healthkit', 'abcdefgh-1', smuggled);
  assert.equal(out.userId, USER);
  assert.equal(JSON.stringify(out).includes('attacker'), false);
  assert.equal('extra' in out.items[0]!, false);
  assert.equal('cursorBefore' in toBrainBatch(USER, 'healthkit', 'abcdefgh-1', { ...body, cursorBefore: undefined }), false);
});
