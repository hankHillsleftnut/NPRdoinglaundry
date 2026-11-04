/** BE4.1a v1: only the caller's checked person-level read crosses this door. */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { freshDatabase } from './support/database.js';
import { pgliteQuery } from './support/pglite-query.js';
import { startHarness } from './support/harness.js';
import { supabaseGoalStore, type GoalDbClient } from '../src/goals/store.js';
import { GoalsReadOut } from '../src/goals/doors.js';
import { DOOR_LIMITS } from '../src/doors/limits.js';
import { MemoryLimiter } from '../src/doors/limits.js';
import { mountGoalDoors } from '../src/goals/doors.js';
import { createDoorKit, type DoorFactory } from '../src/doors/door.js';
import type { GoalReadRow, GoalStore } from '../src/goals/store.js';
import { Router, type Request, type Response, type RequestHandler } from 'express';
import { createLog } from '../src/utils/log.js';

const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const AT = '2026-11-02T12:00:00.000Z';
const fixture = (name: string) => JSON.parse(readFileSync(join(__dirname, '../../docs/team/contracts/fixtures/04', name), 'utf8'));
const line = { key: 'making-room', text: 'you have been making room for music.', guess: true, basedOn: [{ kind: 'entry', at: AT, text: 'i made time to practise.' }] };

test('store isolation and checked-only selection without HTTP', async () => {
  const db = await freshDatabase();
  try {
    await db.exec(`CREATE TABLE goal_reads (id uuid PRIMARY KEY, user_id uuid NOT NULL, checked_at timestamptz, checked jsonb, read jsonb)`);
    const store = supabaseGoalStore(pgliteQuery(db) as unknown as GoalDbClient);
    const insert = async (id: number, user: string, at: string | null, checked: unknown) => db.query(
      `INSERT INTO goal_reads VALUES ($1, $2, $3, $4, $5)`,
      [`00000000-0000-4000-8000-${String(id).padStart(12, '0')}`, user, at, checked === null ? null : JSON.stringify(checked), JSON.stringify({ lines: [{ ...line, text: 'UNCHECKED' }] })],
    );
    assert.equal(await store.latestChecked(USER), null);
    await insert(1, USER, null, { lines: [line] });
    assert.equal(await store.latestChecked(USER), null, 'an unchecked row serves nothing');
    await insert(2, USER, AT, { lines: [line] });
    await insert(3, OTHER, '2026-11-03T12:00:00Z', { lines: [{ ...line, text: 'OTHER' }] });
    assert.deepEqual(await store.latestChecked(USER), { asOf: AT, checked: { lines: [line] } });
    await insert(4, USER, '2026-11-04T12:00:00Z', null);
    assert.deepEqual(await store.latestChecked(USER), { asOf: '2026-11-04T12:00:00.000Z', checked: null });
    await db.exec('DROP TABLE goal_reads');
    await assert.rejects(store.latestChecked(USER), { message: 'goals read failed (42P01)' });
  } finally {
    await db.close();
  }
});

test('door kit enforces checked lines, output validation, logging, auth and read limits without HTTP', async () => {
  let row: GoalReadRow | null = null;
  const store: GoalStore = { latestChecked: async userId => { assert.equal(userId, USER); return row; } };
  const logs: string[] = [];
  const bugs: unknown[] = [];
  let agentCalls = 0;
  const kit = createDoorKit({
    agent: { get: async () => { agentCalls++; throw new Error('unexpected agent'); }, post: async () => { throw new Error('unexpected agent'); }, put: async () => { throw new Error('unexpected agent'); } },
    limiter: new MemoryLimiter(), versions: { minVersion: '1.0 (1)', requireVersion: false },
    now: () => 1_800_000_000_000, log: createLog(s => logs.push(s)), reportBug: e => bugs.push(e),
  });
  let handler: RequestHandler | undefined;
  const door: DoorFactory = spec => { handler = kit(spec); return handler; };
  mountGoalDoors(Router(), door, { goals: store });
  const request = async (user: string | null = USER, query: Record<string, string> = {}) => {
    const result = await new Promise<{ status: number; body: unknown }>(resolve => {
      const req = { method: 'GET', query, params: {}, user: user ? { id: user } : undefined, header: () => undefined } as unknown as Request;
      const reply = {
        statusCode: 200, status(n: number) { this.statusCode = n; return this; },
        setHeader() { return this; },
        json(body: unknown) { resolve({ status: this.statusCode, body }); return this; },
      };
      handler!(req, reply as unknown as Response, () => {});
    });
    return result;
  };
  assert.equal((await request(null)).status, 401);
  assert.deepEqual((await request()).body, { success: true, data: fixture('goals.read.empty.json') });
  row = { asOf: AT, checked: { lines: [line] } };
  assert.deepEqual((await request()).body, { success: true, data: fixture('goals.read.json') });
  row = { asOf: AT, checked: null };
  assert.deepEqual((await request()).body, { success: true, data: { read: null } });
  row = { asOf: AT, checked: { lines: [line, ...['on track', 'BEHIND', 'failing', 'failed', 'great job', 'well done', 'keep it up', 'streak', '%'].map(text => ({ ...line, text }))] } };
  assert.deepEqual((await request()).body, { success: true, data: fixture('goals.read.json') });
  row = { asOf: AT, checked: { lines: [{ ...line, basedOn: [{ kind: 'entry', at: AT, text: 'x'.repeat(180) }] }] } };
  assert.equal(JSON.stringify((await request()).body).includes('x'.repeat(141)), false);
  row = { asOf: AT, checked: { lines: [{ ...line, guess: 'invalid' }] } };
  assert.equal((await request()).status, 500, 'a malformed checked payload is internal, never a partial read');
  row = { asOf: 'invalid', checked: { lines: [line] } };
  assert.equal((await request()).status, 500, 'the output schema is enforced');
  assert.equal(bugs.length, 2);
  assert.equal((await request(USER, { userId: OTHER })).status, 400);
  row = null;
  for (let i = 0; i < DOOR_LIMITS.buckets.read[0]!.max; i++) await request();
  assert.equal((await request()).status, 429);
  assert.equal(agentCalls, 0);
  assert.equal(logs.length, DOOR_LIMITS.buckets.read[0]!.max + 10, 'one log per request');
  for (const s of logs) {
    const log = JSON.parse(s) as Record<string, unknown>;
    assert.equal(log.door, 'goals.read');
    assert.equal(typeof log.status, 'number');
    assert.equal(typeof log.ms, 'number');
    assert.doesNotMatch(s, /making.room|practise|music|invalid.*guess/);
  }
});

test('latest checked read: two people, dropped lines, no unchecked fallback or log text', async () => {
  const db = await freshDatabase();
  await db.exec(`CREATE TABLE goal_reads (id uuid PRIMARY KEY, user_id uuid NOT NULL, created_at timestamptz NOT NULL, checked_at timestamptz, read jsonb, checked jsonb)`);
  const goals = supabaseGoalStore(pgliteQuery(db) as unknown as GoalDbClient);
  const seed = async (id: number, user: string, checkedAt: string | null, checked: unknown) => {
    await db.query(`INSERT INTO goal_reads VALUES ($1, $2, $3, $4, $5, $6)`, [
      `00000000-0000-4000-8000-${String(id).padStart(12, '0')}`, user, `2026-11-${String(id + 1).padStart(2, '0')}T12:00:00Z`, checkedAt,
      JSON.stringify({ lines: [{ ...line, text: 'UNCHECKED_SENTINEL' }] }), checked === null ? null : JSON.stringify(checked),
    ]);
  };
  const h = await startHarness({ goals });
  try {
    const auth = { Authorization: `Bearer ${h.asUser(USER)}` };
    const otherAuth = { Authorization: `Bearer ${h.asUser(OTHER)}` };
    assert.equal((await h.request('GET', '/v2/goals/read')).status, 401);
    assert.deepEqual((await h.request('GET', '/v2/goals/read', undefined, auth)).body, { success: true, data: fixture('goals.read.empty.json') });
    await seed(1, USER, AT, { lines: [line] });
    await seed(2, OTHER, '2026-11-03T12:00:00Z', { lines: [{ ...line, key: 'OTHER_ID', text: 'OTHER_TEXT' }] });
    await seed(3, USER, null, { lines: [{ ...line, text: 'UNCHECKED_ROW' }] });
    const response = await h.request('GET', '/v2/goals/read', undefined, auth);
    assert.equal(response.status, 200);
    assert.deepEqual(response.body, { success: true, data: fixture('goals.read.json') });
    assert.doesNotMatch(JSON.stringify(response.body), /OTHER_|UNCHECKED/);
    assert.match(JSON.stringify((await h.request('GET', '/v2/goals/read', undefined, otherAuth)).body), /OTHER_TEXT/);
    await seed(4, USER, '2026-11-05T12:00:00Z', null);
    assert.deepEqual((await h.request('GET', '/v2/goals/read', undefined, auth)).body, { success: true, data: { read: null } }, 'checked null never falls back to read or an older row');
    const bad = ['on track', 'BEHIND', 'failing', 'failed', 'great job', 'well done', 'keep it up', 'streak', '40%'];
    await seed(5, USER, '2026-11-06T12:00:00Z', { lines: [line, ...bad.map(text => ({ ...line, text }))] });
    const filtered = await h.request('GET', '/v2/goals/read', undefined, auth);
    assert.deepEqual((filtered.body as { data: { read: { lines: unknown[] } } }).data.read.lines, [line]);
    await seed(6, USER, '2026-11-07T12:00:00Z', { lines: [{ ...line, basedOn: [{ kind: 'calendar', at: AT, text: 'x'.repeat(180) }] }] });
    const capped = (await h.request('GET', '/v2/goals/read', undefined, auth)).body as { data: unknown };
    assert.ok(GoalsReadOut.safeParse(capped.data).success);
    assert.equal(JSON.stringify(capped).includes('x'.repeat(141)), false);
    assert.equal(h.agentCalls.length, 0);
    const logs = h.logLines.map(s => JSON.parse(s) as Record<string, unknown>).filter(l => l.door === 'goals.read');
    assert.ok(logs.length >= 6);
    for (const log of logs) {
      assert.equal(typeof log.status, 'number');
      assert.equal(typeof log.ms, 'number');
      assert.doesNotMatch(JSON.stringify(log), /making.room|practise|OTHER_|UNCHECKED|music/);
    }
    assert.equal((await h.request('GET', '/v2/goals/read?userId=other', undefined, auth)).status, 400);
    for (let i = 0; i < DOOR_LIMITS.buckets.read[0]!.max; i++) await h.request('GET', '/v2/ping', undefined, auth);
    assert.equal((await h.request('GET', '/v2/goals/read', undefined, auth)).status, 429, 'shares the read limiter');
  } finally {
    await h.close();
    await db.close();
  }
});
