import assert from 'node:assert/strict';
import test from 'node:test';
import { Router } from 'express';
import { entries as entriesGroup } from '../src/doors/groups/entries.js';
import type { DoorContext, DoorFactory, DoorSpec } from '../src/doors/door.js';
import type { V2RouterDeps } from '../src/doors/groups/group.js';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { doorSuite } from './support/door-suite.js';
import { startHarness } from './support/harness.js';
import type { EntryStore, StoredEntry } from '../src/entries/store.js';
import { mountEntryDoors, SENT_TYPES } from '../src/entries/doors.js';
import { mapTook } from '../src/entries/took.js';

const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const ID = '00000000-0000-4000-8000-000000000101';
const FOREIGN = '00000000-0000-4000-8000-000000000102';
const RECORD = '00000000-0000-4000-8000-000000000103';
const path = `/v2/entries/${ID}/took`;
const route = `GET /lineage/${USER}/entry/${ID}`;
type Took = { items: { kind: string; id: string; text: string; sureness: string }[]; reading: string };
const fixture = (name: string): Took => (JSON.parse(readFileSync(join(__dirname, '../../docs/team/contracts/fixtures/02', name), 'utf8')) as { data: Took }).data;
const expected = fixture('took.json');
const agentBody = {
  reading: 'read',
  items: expected.items.map(({ sureness, ...item }) => ({ ...item, confidence: sureness === 'very sure' ? 0.8 : sureness === 'fairly sure' ? 0.5 : 0.49 })),
};
function store(status: string | null = 'completed'): EntryStore {
  return {
    async get({ userId, id, types }) {
      const owner = id === FOREIGN ? OTHER : USER;
      const contentType = id === RECORD ? 'calendar' : 'journal_entry';
      const entry: StoredEntry = { id, contentType, text: 'test entry', processingStatus: status, at: '2026-10-21T10:00:00.000Z', day: '2026-10-21', atUs: null, clientEntryId: null };
      return { outcome: 'ok', entry: [ID, FOREIGN, RECORD].includes(id) && userId === owner && types.includes(contentType) ? entry : null };
    },
    create: async () => { throw new Error('unused'); },
    today: async () => { throw new Error('unused'); },
    list: async () => { throw new Error('unused'); },
    tombstone: async () => { throw new Error('unused'); },
    tombstoned: async () => { throw new Error('unused'); },
  };
}

doorSuite({
  method: 'GET', path, bucket: 'read',
  invalid: { query: 'userId=someone' },
  otherUsersThing: () => `/v2/entries/${FOREIGN}/took`,
  agent: { route, ok: () => ({ status: 200, body: agentBody }) },
  stores: () => ({ entries: store() }),
  expect: () => expected,
});

test('pending, processing, failed and missing status match took.waiting with zero agent calls', async () => {
  for (const status of ['pending', 'processing', 'failed', null]) {
    const h = await startHarness({ entries: store(status) });
    try {
      const res = await h.request('GET', path, undefined, { Authorization: `Bearer ${h.asUser(USER)}` });
      assert.equal(res.status, 200);
      assert.deepEqual(res.body, { success: true, data: fixture('took.waiting.json') });
      assert.equal(h.agentCalls.length, 0);
    } finally { await h.close(); }
  }
});

test('sureness boundaries, answers, and dropped fields preserve take order', () => {
  const items = [0.49, 0.5, 0.79, 0.8].map((confidence, i) => ({ kind: i === 0 ? 'answer' : 'fact', id: String(i), text: 'test claim', confidence }));
  const mapped = mapTook({ reading: 'read', items: [...items, { kind: 'new_kind', id: 'unknown', text: 'private unknown' }, { kind: 'fact', id: 'empty', text: '' }, { kind: 'answer', id: 'blank', text: '  ' }] });
  assert.deepEqual(mapped.response.items.map((i) => i.sureness), ['just a hunch', 'fairly sure', 'fairly sure', 'very sure']);
  assert.deepEqual(mapped.response.items.map((i) => i.id), ['0', '1', '2', '3']);
  assert.equal(mapped.response.items[0]!.kind, 'answer');
  assert.equal(mapped.dropped, 3);
  assert.equal(mapped.nulled, 0);
  assert.deepEqual(mapTook({ reading: 'waiting', items }).response, fixture('took.waiting.json'));
});

test('ownership and readiness precede the one agent call; options and logs carry counts only', async () => {
  const entryStore = store();
  let spec!: DoorSpec<{ id: string }, ReturnType<typeof mapTook>, unknown>;
  const door = ((s: typeof spec) => {
    if (s.name === 'entries.took') spec = s;
    return (_req: unknown, _res: unknown, next: () => void) => next();
  }) as unknown as DoorFactory;
  mountEntryDoors(Router(), door, { entries: entryStore, startIngest: () => undefined });
  const calls: unknown[] = [];
  const ctx = { userId: USER, timeZone: 'Pacific/Kiritimati', agent: {
    get: async (...args: unknown[]) => { calls.push(args); return agentBody; },
  } } as unknown as DoorContext;
  const originalGet = entryStore.get;
  entryStore.get = async (input) => {
    assert.deepEqual(input, { userId: USER, id: input.id, types: SENT_TYPES, zone: ctx.timeZone });
    return originalGet(input);
  };
  for (const id of [FOREIGN, RECORD, '00000000-0000-4000-8000-000000000999']) {
    await assert.rejects(() => spec.call(ctx, { id }), { code: 'not_found' });
  }
  assert.equal(calls.length, 0);
  const result = await spec.call(ctx, { id: ID });
  assert.deepEqual(spec.map(result, ctx), expected);
  assert.deepEqual(calls, [[`/lineage/${USER}/entry/${ID}`, { timeoutMs: 10_000, retry: 'read' }]]);
  assert.deepEqual(spec.logCounts!(result), { events: 3, dropped: 0, nulledFields: 0 });
  for (const status of ['pending', 'processing', 'failed', null]) {
    entryStore.get = store(status).get;
    assert.deepEqual(spec.map(await spec.call(ctx, { id: ID }), ctx), fixture('took.waiting.json'));
  }
  assert.equal(calls.length, 1);
  const dropped = mapTook({ reading: 'read', items: [{ kind: 'unknown', id: 'unknown', text: 'private words' }] });
  assert.deepEqual(spec.logCounts!(dropped), { events: 0, dropped: 1, nulledFields: 0 });
});

// This registration check needs no socket and proves the door lives in the entries group.
test('the entries group serves GET /entries/:id/took', () => {
  const router = Router();
  const names: string[] = [];
  const door = ((spec: { name: string }) => {
    names.push(spec.name);
    return (_req: unknown, _res: unknown, next: () => void) => next();
  }) as unknown as DoorFactory;
  entriesGroup.mount(router, door, {} as V2RouterDeps);
  assert.ok(names.includes('entries.took'));
  assert.ok(entriesGroup.routes.includes('/v2/entries/:id/took'));
});

const authed = (h: Awaited<ReturnType<typeof startHarness>>) => ({ Authorization: `Bearer ${h.asUser(USER)}` });

test('null confidence reads as just a hunch and is counted apart from dropped', () => {
  const mapped = mapTook({ reading: 'read', items: [{ kind: 'fact', id: 'a', text: 'claim', confidence: null }, { kind: 'answer', id: 'b', text: 'claim' }, { kind: 'bogus', id: 'c', text: 'x' }] });
  assert.deepEqual(mapped.response.items.map((i) => i.sureness), ['just a hunch', 'just a hunch']);
  assert.equal(mapped.dropped, 1);
  assert.equal(mapped.nulled, 2);
});

test('the store says completed but the brain answers waiting: waiting, no items', async () => {
  const h = await startHarness({ entries: store() });
  try {
    h.setAgent({ [route]: () => ({ status: 200, body: { reading: 'waiting', items: [] } }) });
    const res = await h.request('GET', path, undefined, authed(h));
    assert.equal(res.status, 200);
    assert.deepEqual(res.body, { success: true, data: fixture('took.waiting.json') });
    assert.equal(h.agentCalls.length, 1);
  } finally { await h.close(); }
});

test('an empty or malformed brain body is a 502, never a 500', async () => {
  for (const body of [undefined, null, {}, { reading: 'read' }, { reading: 'read', items: {} }, { reading: 'read', items: 'abc' }, []]) {
    const h = await startHarness({ entries: store() });
    try {
      h.setAgent({ [route]: () => ({ status: 200, body }) });
      const res = await h.request('GET', path, undefined, authed(h));
      assert.equal(res.status, 502, JSON.stringify(body));
    } finally { await h.close(); }
  }
});

test('a malformed id is refused before the store or the brain', async () => {
  const h = await startHarness({ entries: store() });
  try {
    const res = await h.request('GET', '/v2/entries/not-a-uuid/took', undefined, authed(h));
    assert.equal(res.status, 400);
    assert.equal(h.agentCalls.length, 0);
  } finally { await h.close(); }
});

test('a store that has no user answers unauthenticated, with no brain call', async () => {
  const calls: unknown[] = [];
  const noUser: EntryStore = { ...store(), get: async () => ({ outcome: 'no_user', entry: null }) };
  let spec!: DoorSpec<{ id: string }, ReturnType<typeof mapTook>, unknown>;
  const door = ((s: typeof spec) => { if (s.name === 'entries.took') spec = s; return (_q: unknown, _r: unknown, next: () => void) => next(); }) as unknown as DoorFactory;
  mountEntryDoors(Router(), door, { entries: noUser, startIngest: () => undefined });
  const ctx = { userId: USER, timeZone: 'UTC', agent: { get: async (...a: unknown[]) => { calls.push(a); return agentBody; } } } as unknown as DoorContext;
  await assert.rejects(() => spec.call(ctx, { id: ID }), { code: 'unauthenticated' });
  assert.equal(calls.length, 0);
});
