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
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const EX = id(101), FACT = id(102), ANS = id(103), HYP = id(104), GOAL = id(105), THEIRS = id(106);

/** `goal_reads.checked` as the brain writes it (retrospect-agent src/goals/read-check.ts `Checked`): lines keyed by line key, cites by prefix. */
const stored = (lines: Record<string, { text: string; cites: string[]; guess: boolean }>, dropped: Record<string, string> = {}) => ({ v: 1, lines, dropped });
const brainLine = { text: 'you have been making room for music.', cites: [`ex:${EX}`], guess: true };
const storedRow = stored({ wants: brainLine });
/** What the app decodes (GoalsReadOut, Backend.Goals.Line): an array, with `key` inside each line and `basedOn` resolved. */
const excerpt = { kind: 'excerpt', at: AT, text: 'i made time to practise.' };
const line = { key: 'wants', text: brainLine.text, guess: true, basedOn: [excerpt] };

test('store isolation and checked-only selection without HTTP', async () => {
  const db = await freshDatabase();
  try {
    await db.exec(`CREATE TABLE goal_reads (id uuid PRIMARY KEY, user_id uuid NOT NULL, checked_at timestamptz, checked jsonb, read jsonb)`);
    const store = supabaseGoalStore(pgliteQuery(db) as unknown as GoalDbClient);
    const insert = async (n: number, user: string, at: string | null, value: unknown) => db.query(
      `INSERT INTO goal_reads VALUES ($1, $2, $3, $4, $5)`,
      [id(n), user, at, value === null ? null : JSON.stringify(value), JSON.stringify({ v: 2, lines: { wants: { text: 'UNCHECKED', cites: [] } }, guesses: [] })],
    );
    assert.equal(await store.latestChecked(USER), null);
    await insert(1, USER, null, storedRow);
    assert.equal(await store.latestChecked(USER), null, 'an unchecked row serves nothing');
    await insert(2, USER, AT, storedRow);
    await insert(3, OTHER, '2026-11-03T12:00:00Z', stored({ wants: { ...brainLine, text: 'OTHER' } }));
    assert.deepEqual(await store.latestChecked(USER), { asOf: AT, checked: storedRow });
    await insert(4, USER, '2026-11-04T12:00:00Z', null);
    assert.deepEqual(await store.latestChecked(USER), { asOf: '2026-11-04T12:00:00.000Z', checked: null });
    await db.exec('DROP TABLE goal_reads');
    await assert.rejects(store.latestChecked(USER), { message: 'goals read failed (42P01)' });
  } finally {
    await db.close();
  }
});

/** The brain's evidence tables (`goals` is already in the schema), reduced to the columns the cites are resolved from (retrospect-agent src/goals/read.ts buildEvidence). */
async function evidenceTables(db: Awaited<ReturnType<typeof freshDatabase>>) {
  await db.exec(`
    CREATE TABLE assertions (id uuid PRIMARY KEY, user_id uuid NOT NULL, predicate text NOT NULL, object_value jsonb, status text NOT NULL, created_at timestamptz NOT NULL);
    CREATE TABLE assertion_evidence (id uuid PRIMARY KEY, user_id uuid NOT NULL, excerpt text, created_at timestamptz NOT NULL);
    CREATE TABLE current_answers (answer_id uuid PRIMARY KEY, user_id uuid NOT NULL, domain_id text NOT NULL, answer text NOT NULL, last_moved_at timestamptz);
    CREATE TABLE hypotheses (id uuid PRIMARY KEY, user_id uuid NOT NULL, question text NOT NULL, status text NOT NULL, status_at timestamptz);`);
  const q = (sql: string, ...p: unknown[]) => db.query(sql, p);
  for (const user of [USER, OTHER]) await q(`INSERT INTO users (id, apple_user_id) VALUES ($1, $2)`, user, `apple-${user}`);
  await q(`INSERT INTO assertions VALUES ($1,$2,'stated_goal',$3,'active',$4)`, FACT, USER, JSON.stringify({ raw: 'i want to ship the app' }), '2026-10-30T09:00:00Z');
  await q(`INSERT INTO assertions VALUES ($1,$2,'stated_goal',$3,'active',$4)`, THEIRS, OTHER, JSON.stringify({ raw: 'OTHER_FACT' }), '2026-10-30T09:00:00Z');
  await q(`INSERT INTO assertion_evidence VALUES ($1,$2,$3,$4)`, EX, USER, 'i made time to practise.', AT);
  await q(`INSERT INTO current_answers VALUES ($1,$2,'want',$3,$4)`, ANS, USER, 'to make music', '2026-11-01T10:00:00Z');
  await q(`INSERT INTO hypotheses VALUES ($1,$2,'is music a way to rest?','confirmed',$3)`, HYP, USER, '2026-11-01T11:00:00Z');
  await q(`INSERT INTO goals (id, user_id, title, description, created_at) VALUES ($1,$2,'finish the album','by spring',$3)`, GOAL, USER, '2026-10-01T08:00:00Z');
}

test('cites resolve to this person\'s own evidence, with the brain\'s kinds, and nothing else', async () => {
  const db = await freshDatabase();
  try {
    await evidenceTables(db);
    const store = supabaseGoalStore(pgliteQuery(db) as unknown as GoalDbClient);
    const got = await store.evidence(USER, [`fact:${FACT}`, `ex:${EX}`, `ans:${ANS}`, `hyp:${HYP}`, `goal:${GOAL}`, `fact:${THEIRS}`, `ex:${id(999)}`, 'fact:not-a-uuid', 'nope:' + FACT, 'constructor:' + FACT, FACT]);
    assert.deepEqual([...got.keys()].sort(), [`ans:${ANS}`, `ex:${EX}`, `fact:${FACT}`, `goal:${GOAL}`, `hyp:${HYP}`].sort(), "another person's id, a missing row and malformed cites resolve to nothing");
    assert.deepEqual(got.get(`fact:${FACT}`), { kind: 'stated_goal', at: '2026-10-30T09:00:00.000Z', text: 'i want to ship the app' });
    assert.deepEqual(got.get(`ex:${EX}`), excerpt);
    assert.deepEqual(got.get(`ans:${ANS}`), { kind: 'answer_want', at: '2026-11-01T10:00:00.000Z', text: 'to make music' });
    assert.deepEqual(got.get(`hyp:${HYP}`), { kind: 'hypothesis', at: '2026-11-01T11:00:00.000Z', text: 'is music a way to rest? (they said yes)' });
    assert.deepEqual(got.get(`goal:${GOAL}`), { kind: 'goal_title', at: '2026-10-01T08:00:00.000Z', text: 'finish the album — by spring' });
    assert.equal((await store.evidence(OTHER, [`fact:${FACT}`, `ex:${EX}`])).size, 0, 'scoped to the caller');
    assert.equal((await store.evidence(USER, [])).size, 0);
    await db.query(`UPDATE assertions SET status = 'rejected' WHERE id = $1`, [FACT]);
    await db.query(`UPDATE hypotheses SET status = 'open' WHERE id = $1`, [HYP]);
    assert.deepEqual([...(await store.evidence(USER, [`fact:${FACT}`, `hyp:${HYP}`])).keys()], [], 'a rejected fact and an unanswered hypothesis are not shown');
    await db.exec('DROP TABLE current_answers');
    await assert.rejects(store.evidence(USER, [`ans:${ANS}`]), { message: 'goals evidence failed (ans, 42P01)' });
  } finally {
    await db.close();
  }
});

test('door kit enforces checked lines, output validation, logging, auth and read limits without HTTP', async () => {
  let row: GoalReadRow | null = null;
  const asked: string[][] = [];
  const store: GoalStore = {
    latestChecked: async userId => { assert.equal(userId, USER); return row; },
    evidence: async (userId, cites) => { assert.equal(userId, USER); asked.push([...cites]); return new Map(cites.includes(`ex:${EX}`) ? [[`ex:${EX}`, excerpt]] : []); },
  };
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
  const read = (lines: unknown[]) => ({ success: true, data: { read: { asOf: AT, lines } } });
  row = { asOf: AT, checked: storedRow };
  assert.deepEqual((await request()).body, read([line]));
  assert.deepEqual(asked, [[`ex:${EX}`]]);
  assert.ok(GoalsReadOut.safeParse(fixture('goals.read.json')).success, 'the contract fixture and this output are one shape');
  row = { asOf: AT, checked: null };
  assert.deepEqual((await request()).body, { success: true, data: { read: null } });
  const verdicts = ['on track', 'BEHIND', 'failing', 'failed', 'great job', 'well done', 'keep it up', 'streak', '%'];
  row = { asOf: AT, checked: stored({ wants: brainLine, shootingToward: { ...brainLine, text: verdicts[0]! }, whereTheyAre: { ...brainLine, text: 'you are 40% there' }, couldAchieve: { ...brainLine, cites: [`ex:${EX}`, `ex:${id(998)}`] } }) };
  assert.deepEqual((await request()).body, read([line, { ...line, key: 'couldAchieve' }]), 'verdict lines dropped by text; lines in the brain\'s order; a cite with no row is left out');
  for (const text of verdicts) {
    row = { asOf: AT, checked: stored({ wants: { ...brainLine, text } }) };
    assert.deepEqual((await request()).body, read([]), `a line with ${text} is dropped`);
  }
  row = { asOf: AT, checked: stored({ wants: { ...brainLine, cites: ['fact:' + id(1)] } }) };
  assert.deepEqual((await request()).body, read([{ ...line, basedOn: [] }]), 'evidence that cannot be found leaves the line with an empty basedOn');
  row = { asOf: AT, checked: { v: 1, lines: { wants: brainLine, mystery: { text: 'from a newer brain', cites: [], guess: false } }, dropped: { whereTheyAre: 'quote_failed' } } };
  assert.deepEqual((await request()).body, read([line]), 'unknown line keys and the dropped codes are never shown');
  row = { asOf: AT, checked: { v: 1, lines: {}, dropped: { wants: 'no_cite' } } };
  assert.deepEqual((await request()).body, read([]));
  const long = new Map([[`ex:${EX}`, { ...excerpt, text: 'x'.repeat(180) }]]);
  store.evidence = async () => long;
  row = { asOf: AT, checked: storedRow };
  const capped = (await request()).body as { data: { read: { lines: Array<{ basedOn: Array<{ text: string }> }> } } };
  assert.equal(capped.data.read.lines[0]!.basedOn[0]!.text, 'x'.repeat(140));
  store.evidence = async () => new Map([[`ex:${EX}`, excerpt]]);
  row = { asOf: AT, checked: stored({ wants: { ...brainLine, guess: 'invalid' as unknown as boolean } }) };
  assert.equal((await request()).status, 500, 'a malformed checked payload is internal, never a partial read');
  row = { asOf: AT, checked: { lines: [{ key: 'wants', text: 'the old assumed shape', guess: false, basedOn: [] }] } };
  assert.equal((await request()).status, 500, 'only the brain\'s stored shape is read');
  row = { asOf: 'invalid', checked: storedRow };
  assert.equal((await request()).status, 500, 'the output schema is enforced');
  assert.equal(bugs.length, 3);
  assert.equal((await request(USER, { userId: OTHER })).status, 400);
  row = null;
  for (let i = 0; i < DOOR_LIMITS.buckets.read[0]!.max; i++) await request();
  assert.equal((await request()).status, 429);
  assert.equal(agentCalls, 0);
  assert.equal(logs.length, DOOR_LIMITS.buckets.read[0]!.max + 23, 'one log per request');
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
  await evidenceTables(db);
  const goals = supabaseGoalStore(pgliteQuery(db) as unknown as GoalDbClient);
  const seed = async (n: number, user: string, checkedAt: string | null, value: unknown) => {
    await db.query(`INSERT INTO goal_reads VALUES ($1, $2, $3, $4, $5, $6)`, [
      id(n), user, `2026-11-${String(n + 1).padStart(2, '0')}T12:00:00Z`, checkedAt,
      JSON.stringify({ v: 2, lines: { wants: { text: 'UNCHECKED_SENTINEL', cites: [`ex:${EX}`] } }, guesses: [] }), value === null ? null : JSON.stringify(value),
    ]);
  };
  const h = await startHarness({ goals });
  try {
    const auth = { Authorization: `Bearer ${h.asUser(USER)}` };
    const otherAuth = { Authorization: `Bearer ${h.asUser(OTHER)}` };
    assert.equal((await h.request('GET', '/v2/goals/read')).status, 401);
    assert.deepEqual((await h.request('GET', '/v2/goals/read', undefined, auth)).body, { success: true, data: fixture('goals.read.empty.json') });
    await seed(1, USER, AT, storedRow);
    await seed(2, OTHER, '2026-11-03T12:00:00Z', stored({ wants: { text: 'OTHER_TEXT', cites: [`fact:${FACT}`, `fact:${THEIRS}`], guess: false } }));
    await seed(3, USER, null, stored({ wants: { ...brainLine, text: 'UNCHECKED_ROW' } }));
    const response = await h.request('GET', '/v2/goals/read', undefined, auth);
    assert.equal(response.status, 200);
    assert.deepEqual(response.body, { success: true, data: { read: { asOf: AT, lines: [line] } } });
    assert.doesNotMatch(JSON.stringify(response.body), /OTHER_|UNCHECKED/);
    const theirs = JSON.stringify((await h.request('GET', '/v2/goals/read', undefined, otherAuth)).body);
    assert.match(theirs, /OTHER_TEXT/);
    assert.match(theirs, /OTHER_FACT/, 'their own cite resolves for them');
    assert.doesNotMatch(theirs, /ship the app/, "and the other person's fact does not");
    await seed(4, USER, '2026-11-05T12:00:00Z', null);
    assert.deepEqual((await h.request('GET', '/v2/goals/read', undefined, auth)).body, { success: true, data: { read: null } }, 'checked null never falls back to read or an older row');
    const bad = ['on track', 'BEHIND', 'failing', 'failed', 'great job', 'well done', 'keep it up', 'streak', '40%'];
    await seed(5, USER, '2026-11-06T12:00:00Z', stored({
      wants: brainLine,
      couldAchieve: { text: 'you could make an album.', cites: [`goal:${GOAL}`, `ans:${ANS}`, `hyp:${HYP}`, `fact:${FACT}`], guess: true },
      ...Object.fromEntries(bad.map((text, i) => [`bad${i}`, { ...brainLine, text }])),
    }, { shootingToward: 'quote_failed' }));
    const filtered = await h.request('GET', '/v2/goals/read', undefined, auth);
    const lines = (filtered.body as { data: { read: { lines: Array<{ key: string; guess: boolean; basedOn: unknown[] }> } } }).data.read.lines;
    assert.deepEqual(lines.map(l => [l.key, l.guess, l.basedOn.length]), [['wants', true, 1], ['couldAchieve', true, 4]]);
    assert.deepEqual(lines[1]!.basedOn, [
      { kind: 'goal_title', at: '2026-10-01T08:00:00.000Z', text: 'finish the album — by spring' },
      { kind: 'answer_want', at: '2026-11-01T10:00:00.000Z', text: 'to make music' },
      { kind: 'hypothesis', at: '2026-11-01T11:00:00.000Z', text: 'is music a way to rest? (they said yes)' },
      { kind: 'stated_goal', at: '2026-10-30T09:00:00.000Z', text: 'i want to ship the app' },
    ], 'basedOn follows the order of the cites');
    await db.query(`UPDATE assertion_evidence SET excerpt = $1`, ['x'.repeat(180)]);
    const capped = (await h.request('GET', '/v2/goals/read', undefined, auth)).body as { data: unknown };
    assert.ok(GoalsReadOut.safeParse(capped.data).success);
    assert.equal(JSON.stringify(capped).includes('x'.repeat(141)), false);
    assert.equal(JSON.stringify(capped).includes('x'.repeat(140)), true);
    assert.equal(h.agentCalls.length, 0);
    const logs = h.logLines.map(s => JSON.parse(s) as Record<string, unknown>).filter(l => l.door === 'goals.read');
    assert.ok(logs.length >= 6);
    for (const log of logs) {
      assert.equal(typeof log.status, 'number');
      assert.equal(typeof log.ms, 'number');
      assert.doesNotMatch(JSON.stringify(log), /making.room|practise|OTHER_|UNCHECKED|music|ship the app/);
    }
    assert.equal((await h.request('GET', '/v2/goals/read?userId=other', undefined, auth)).status, 400);
    for (let i = 0; i < DOOR_LIMITS.buckets.read[0]!.max; i++) await h.request('GET', '/v2/ping', undefined, auth);
    assert.equal((await h.request('GET', '/v2/goals/read', undefined, auth)).status, 429, 'shares the read limiter');
  } finally {
    await h.close();
    await db.close();
  }
});
