/**
 * Security sweep 15 Nov, P4, with founder decision F266: disconnecting a source stops it (the brain revokes
 * the grant and deletes the stored token) and deletes none of its data.
 */
import assert from 'node:assert/strict';
import test from 'node:test';
import { disconnectSource, type DisconnectDeps } from '../src/sources/disconnect.js';

function fakes(matched: string[]) {
  const calls: string[] = [];
  const deps: DisconnectDeps = {
    markDisconnected: async (userId, match, nowIso) => { calls.push(`mark ${userId} ${JSON.stringify(match)} ${nowIso}`); return matched; },
    stop: async (connectionId, userId) => { calls.push(`stop ${connectionId} ${userId}`); },
    now: () => Date.parse('2026-11-15T10:00:00Z'),
  };
  return { deps, calls };
}

test('a disconnect marks the connection, then has the brain stop it; nothing asks for a data delete', async () => {
  const { deps, calls } = fakes(['c1']);
  assert.deepEqual(await disconnectSource(deps, 'u1', { connectionId: 'c1' }), { outcome: 'disconnected', connectionIds: ['c1'] });
  assert.deepEqual(calls, ['mark u1 {"connectionId":"c1"} 2026-11-15T10:00:00.000Z', 'stop c1 u1']);
  assert.equal(Object.keys(deps).some((k) => /delet|forget/i.test(k)), false, 'disconnect has no data-delete step (F266)');
});

test('by provider, every matching connection of the person is stopped', async () => {
  const { deps, calls } = fakes(['c1', 'c2']);
  await disconnectSource(deps, 'u1', { providerId: 'gmail' });
  assert.deepEqual(calls.slice(1), ['stop c1 u1', 'stop c2 u1']);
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
