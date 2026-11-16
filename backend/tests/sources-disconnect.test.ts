/**
 * Security sweep 15 Nov, P4, with founder decision F266: disconnecting a source stops it (the brain revokes
 * the grant and deletes the stored token) and deletes none of its data.
 */
import assert from 'node:assert/strict';
import test from 'node:test';
import { disconnectSource, type DisconnectDeps } from '../src/sources/disconnect.js';

function fakes(matched: string[], failing: string[] = []) {
  const calls: string[] = [];
  const deps: DisconnectDeps = {
    find: async (userId, match) => { calls.push(`find ${userId} ${JSON.stringify(match)}`); return matched; },
    markDisconnected: async (userId, ids, nowIso) => { calls.push(`mark ${userId} ${ids.join(',')} ${nowIso}`); },
    stop: async (connectionId, userId) => {
      calls.push(`stop ${connectionId} ${userId}`);
      if (failing.includes(connectionId)) throw new Error('brain unreachable');
    },
    now: () => Date.parse('2026-11-15T10:00:00Z'),
  };
  return { deps, calls };
}

test('a disconnect has the brain stop the connection, then marks it; nothing asks for a data delete', async () => {
  const { deps, calls } = fakes(['c1']);
  assert.deepEqual(await disconnectSource(deps, 'u1', { connectionId: 'c1' }), { outcome: 'disconnected', connectionIds: ['c1'] });
  assert.deepEqual(calls, ['find u1 {"connectionId":"c1"}', 'stop c1 u1', 'mark u1 c1 2026-11-15T10:00:00.000Z']);
  assert.equal(Object.keys(deps).some((k) => /delet|forget/i.test(k)), false, 'disconnect has no data-delete step (F266)');
});

test('by provider, every matching connection of the person is stopped', async () => {
  const { deps, calls } = fakes(['c1', 'c2']);
  await disconnectSource(deps, 'u1', { providerId: 'gmail' });
  assert.deepEqual(calls.slice(1), ['stop c1 u1', 'stop c2 u1', 'mark u1 c1,c2 2026-11-15T10:00:00.000Z']);
});

test('when the brain cannot stop it, the connection is not marked and the disconnect fails, so it can be retried', async () => {
  const { deps, calls } = fakes(['c1'], ['c1']);
  await assert.rejects(disconnectSource(deps, 'u1', { connectionId: 'c1' }), /brain stop failed for 1 of 1/);
  assert.equal(calls.some((c) => c.startsWith('mark')), false, 'the row stays connected');
});

test('one failed stop does not skip the others: the rest are stopped and marked, and the failure is reported', async () => {
  const { deps, calls } = fakes(['c1', 'c2', 'c3'], ['c1']);
  await assert.rejects(disconnectSource(deps, 'u1', { providerId: 'gmail' }), /brain stop failed for 1 of 3/);
  assert.deepEqual(calls.slice(1), ['stop c1 u1', 'stop c2 u1', 'stop c3 u1', 'mark u1 c2,c3 2026-11-15T10:00:00.000Z']);
});

test('no matching connection is not found, and the brain is not called', async () => {
  const { deps, calls } = fakes([]);
  assert.deepEqual(await disconnectSource(deps, 'u1', { connectionId: 'nope' }), { outcome: 'not_found' });
  assert.equal(calls.length, 1);
});

test('the disconnect module never imports the data-delete call', async () => {
  const { readFileSync } = await import('node:fs');
  const { join } = await import('node:path');
  const source = readFileSync(join(__dirname, '../src/sources/disconnect.ts'), 'utf8');
  assert.equal(source.includes('requestAgentIntegrationDataDeletion'), false);
});
