/** The tester dashboard: its reads (columns, per-person filters, one part failing alone) and its admin routes. */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import type { AddressInfo } from 'node:net';
import { join } from 'node:path';
import test from 'node:test';
import express from 'express';
import { mountAdmin } from '../src/routes/admin-mount.js';
import { summarizeIntake, summarizeUsage, supabaseTesterReader, type QueryResult, type TesterDb, type TesterFilter, type TesterReader } from '../src/testers/read.js';
import type { AgentDoorClient } from '../src/doors/agent.js';

const SECRET = 'admin-secret-for-tests';
const PUBLIC_DIR = join(__dirname, '..', 'src', 'public');
const ALICE = '11111111-1111-4111-8111-111111111111';
const BOB = '22222222-2222-4222-8222-222222222222';
const NOW = Date.parse('2026-12-07T12:00:00Z');

interface Call { table: string; cols: string; head: boolean; filters: Array<[string, string, unknown]>; range?: [number, number] }
type Answer = (c: Call) => QueryResult;

/** A recording stand-in for the supabase-js builder: every call is kept, and `answer` decides each result. */
function fakeDb(answer: Answer) {
  const calls: Call[] = [];
  const db: TesterDb = {
    from(table) {
      return {
        select(cols, options) {
          const call: Call = { table, cols, head: options?.head === true, filters: [] };
          calls.push(call);
          const f: TesterFilter = {
            eq: (c, v) => { call.filters.push(['eq', c, v]); return f; },
            not: (c, _o, v) => { call.filters.push(['not', c, v]); return f; },
            gte: (c, v) => { call.filters.push(['gte', c, v]); return f; },
            order: () => f,
            limit: () => f,
            range: (a, b) => { call.range = [a, b]; return f; },
            then: (ok, bad) => Promise.resolve(answer(call)).then(ok, bad),
          };
          return f;
        },
      };
    },
  };
  return { db, calls };
}

const rowsOf = (data: unknown[]): QueryResult => ({ data, error: null, count: data.length });
const missing = (code: string): QueryResult => ({ data: null, error: { code } });
const filterOf = (c: Call, col: string) => c.filters.find((f) => f[1] === col)?.[2];

/** Alice has a source, three items (one failed), a goal, a pattern, spend, an invite; Bob has nothing. */
function world(over: Partial<Record<string, (c: Call) => QueryResult>> = {}): Answer {
  const mine = (c: Call, rs: Array<Record<string, unknown>>) => rowsOf(filterOf(c, 'user_id') === ALICE ? rs : []);
  const base: Record<string, Answer> = {
    users: (c) => {
      const all = [{ id: ALICE, email: 'a@example.com', first_name: 'Alice', access: 'member', created_at: '2026-12-01T00:00:00Z' }, { id: BOB, email: null, first_name: null, access: null, created_at: '2026-12-02T00:00:00Z' }];
      const id = filterOf(c, 'id');
      return rowsOf(id ? all.filter((u) => u.id === id) : all);
    },
    invites: (c) => (filterOf(c, 'owner_user_id') ? rowsOf([]) : rowsOf([{ kind: 'founder', owner_user_id: null, used_by_user_id: ALICE, used_at: '2026-12-01T00:00:00Z' }])),
    devices: () => rowsOf([{ user_id: ALICE, app_version: '1.0 (2612051800)', last_seen_at: '2026-12-06T00:00:00Z' }]),
    integration_connections: (c) => (filterOf(c, 'user_id') ? mine(c, [{ id: 'c1', provider_id: 'google_calendar', collection_mode: 'oauth_api', status: 'connected', connected_at: '2026-12-02T00:00:00Z' }])
      : rowsOf([{ user_id: ALICE, provider_id: 'google_calendar', status: 'connected' }])),
    integration_sync_states: () => rowsOf([{ connection_id: 'c1', last_success_at: '2026-12-06T00:00:00Z', consecutive_failures: 0 }]),
    raw_content: (c) => {
      const rs = [
        { content_type: 'text_entry', processing_status: 'completed', created_at: '2026-12-06T10:00:00Z' },
        { content_type: 'text_entry', processing_status: 'failed', created_at: '2026-12-05T10:00:00Z' },
        { content_type: 'google_calendar', processing_status: 'pending', created_at: '2026-12-04T10:00:00Z' },
      ];
      if (c.head) return { data: null, error: null, count: filterOf(c, 'user_id') === ALICE ? (filterOf(c, 'processing_status') === 'failed' ? 1 : 3) : 0 };
      return mine(c, rs);
    },
    goals: (c) => (c.head ? { data: null, error: null, count: filterOf(c, 'user_id') === ALICE ? 1 : 0 }
      : mine(c, [{ id: 'g1', title: 'Ship Kitchen Table', description: null, is_active: true, status: 'active', last_mentioned_at: '2026-12-05T00:00:00Z', created_at: '2026-12-02T00:00:00Z' }])),
    assertions: (c) => mine(c, [{ status: 'active' }, { status: 'active' }, { status: 'superseded' }]),
    question_answers: (c) => ({ data: null, error: null, count: filterOf(c, 'user_id') === ALICE ? 2 : 0 }),
    hypotheses: (c) => mine(c, [{ status: 'confirmed' }]),
    behavior_patterns: (c) => mine(c, [{ label: 'Plans late at night', status: 'live' }]),
    user_understanding: (c) => mine(c, [{ version: 4, created_at: '2026-12-06T00:00:00Z' }]),
    daily_briefs: (c) => mine(c, [{ brief_date: '2026-12-06', kind: 'brief', audio_status: 'ready' }]),
    podcast_episodes: (c) => mine(c, []),
    spend_ledger: (c) => mine(c, [{ at: '2026-12-06T00:00:00Z', kind: 'brief', usd: '0.40' }, { at: '2026-10-01T00:00:00Z', kind: 'episode', usd: 1 }]),
    usage_events: () => missing('42P01'),
  };
  return (c) => (over[c.table] ?? base[c.table] ?? (() => missing('42P01')))(c);
}

const portraitAgent = (answer: unknown): AgentDoorClient => ({
  get: async <T>() => answer as T,
  post: async () => { throw new Error('the dashboard never posts to the brain'); },
  put: async () => { throw new Error('the dashboard never puts to the brain'); },
});
const BRAIN = { builtAt: '2026-12-06T00:00:00Z', slots: {} };

test('the person page never reads what someone wrote, a goal embedding, or every column', async () => {
  const { db, calls } = fakeDb(world());
  await supabaseTesterReader({ db, agent: portraitAgent(BRAIN), now: () => NOW, report: () => undefined }).person(ALICE);
  await supabaseTesterReader({ db, now: () => NOW, report: () => undefined }).list();
  for (const c of calls) {
    const cols = c.cols.split(',').map((s) => s.trim());
    assert.ok(!cols.includes('*'), `${c.table} selects *`);
    assert.ok(!cols.includes('content'), `${c.table} selects content`);
    assert.ok(!cols.includes('embedding'), `${c.table} selects embedding`);
    assert.ok(!cols.some((x) => /token|secret|ciphertext|^code_hash$|^script$/.test(x)), `${c.table} selects ${c.cols}`);
  }
});

test('every read on the person page is scoped to that person', async () => {
  const { db, calls } = fakeDb(world());
  await supabaseTesterReader({ db, agent: portraitAgent(BRAIN), now: () => NOW, report: () => undefined }).person(ALICE);
  // The shared base reads (the people list's profile columns) are the only unscoped ones.
  const shared = new Set(['devices', 'invites:used', 'integration_connections:all', 'users:all', 'usage_events:probe']);
  for (const c of calls) {
    const key = c.table === 'invites' && !filterOf(c, 'owner_user_id') ? 'invites:used'
      : c.table === 'integration_connections' && !filterOf(c, 'user_id') ? 'integration_connections:all'
        : c.table === 'users' && !filterOf(c, 'id') ? 'users:all'
          : c.table === 'usage_events' && c.head ? 'usage_events:probe' : c.table;
    if (shared.has(key)) continue;
    const scope = filterOf(c, 'user_id') ?? filterOf(c, 'id') ?? filterOf(c, 'owner_user_id') ?? filterOf(c, 'connection_id');
    assert.ok(scope === ALICE || (c.table === 'integration_sync_states' && scope === 'c1'), `${c.table} is not scoped: ${JSON.stringify(c.filters)}`);
  }
});

test('the person page reads each stage of the pipeline', async () => {
  const { db } = fakeDb(world());
  const page = await supabaseTesterReader({ db, agent: portraitAgent(BRAIN), now: () => NOW, report: () => undefined }).person(ALICE);
  assert.ok(page);
  assert.equal(page.profile.name, 'Alice');
  assert.deepEqual(page.profile.invite, { kind: 'founder', usedAt: '2026-12-01T00:00:00Z', fromUserId: null });
  assert.equal(page.profile.appVersion, '1.0 (2612051800)');
  assert.deepEqual(page.sources.ok && page.sources.data.map((s) => [s.provider, s.status, s.lastSuccessAt]), [['google_calendar', 'connected', '2026-12-06T00:00:00Z']]);
  assert.ok(page.intake.ok);
  assert.equal(page.intake.data.total, 3);
  assert.deepEqual(page.intake.data.byType.map((r) => [r.type, r.total, r.done, r.waiting, r.failed]), [['text_entry', 2, 1, 0, 1], ['google_calendar', 1, 0, 1, 0]]);
  assert.deepEqual(page.learned.ok && page.learned.data, { facts: { active: 2, superseded: 1 }, answers: 2, guesses: { confirmed: 1 }, patterns: [{ label: 'Plans late at night', status: 'live' }] });
  assert.deepEqual(page.goals.ok && page.goals.data.map((g) => [g.title, g.status]), [['Ship Kitchen Table', 'active']]);
  assert.deepEqual(page.understanding.ok && page.understanding.data, { version: 4, at: '2026-12-06T00:00:00Z' });
  assert.ok(page.portrait.ok);
  assert.equal(page.portrait.data.empty.length, 7);
  assert.deepEqual(page.gaveBack.ok && page.gaveBack.data.briefs, [{ date: '2026-12-06', kind: 'brief', audio: 'ready' }]);
  assert.ok(page.spend.ok);
  assert.equal(page.spend.data.last30Usd, 0.4);
  assert.equal(page.spend.data.totalUsd, 1.4);
  assert.equal(page.usage, null, 'no usage part before migration 048');
});

test('one unreadable brain table fails its own part only, with the table and code and nothing else', async () => {
  const reported: unknown[] = [];
  const { db } = fakeDb(world({ behavior_patterns: () => missing('42703') }));
  const page = await supabaseTesterReader({ db, agent: portraitAgent({ nope: true }), now: () => NOW, report: (e) => reported.push(e) }).person(ALICE);
  assert.ok(page);
  assert.deepEqual(page.learned, { ok: false, error: 'behavior_patterns: 42703' });
  assert.deepEqual(page.portrait, { ok: false, error: 'portrait: unexpected shape' });
  assert.ok(page.goals.ok && page.intake.ok && page.sources.ok && page.spend.ok);
  assert.equal(reported.length, 2);
});

test('goals fall back to the app columns when the brain columns are not there', async () => {
  const { db } = fakeDb(world({
    goals: (c) => (c.cols.includes('status') ? missing('42703') : rowsOf(filterOf(c, 'user_id') === ALICE ? [{ id: 'g1', title: 'Run a marathon', description: 'by May', is_active: false, created_at: '2026-12-02T00:00:00Z' }] : [])),
  }));
  const page = await supabaseTesterReader({ db, now: () => NOW, report: () => undefined }).person(ALICE);
  assert.deepEqual(page?.goals.ok && page.goals.data.map((g) => [g.title, g.status, g.description]), [['Run a marathon', 'inactive', 'by May']]);
  assert.deepEqual(page?.portrait, { ok: false, error: 'read failed' });
});

test('usage shows once usage_events exists', async () => {
  const { db } = fakeDb(world({
    usage_events: (c) => (c.head ? { data: null, error: null, count: 2 } : rowsOf(filterOf(c, 'user_id') === ALICE ? [
      { name: 'you.portrait', kind: 'track', source: 'server', session_id: null, occurred_at: '2026-12-06T10:00:00Z' },
      { name: 'home', kind: 'screen', source: 'app', session_id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', occurred_at: '2026-12-06T09:00:00Z' },
    ] : [])),
  }));
  const reader = supabaseTesterReader({ db, now: () => NOW, report: () => undefined });
  const page = await reader.person(ALICE);
  assert.ok(page?.usage?.ok);
  assert.deepEqual(page.usage.data.byName, { 'you.portrait': 1, home: 1 });
  assert.equal(page.usage.data.sessions, 1);
  const list = await reader.list();
  assert.deepEqual(list.find((p) => p.userId === ALICE)?.lastEventAt, { ok: true, data: '2026-12-06T10:00:00Z' });
});

test('the people list carries each person\'s invite, sources, items, failures and goals', async () => {
  const { db } = fakeDb(world());
  const list = await supabaseTesterReader({ db, now: () => NOW, report: () => undefined }).list();
  assert.deepEqual(list.map((p) => p.userId), [ALICE, BOB]);
  const a = list[0]!;
  assert.deepEqual([a.sources, a.items, a.goals, a.lastEventAt], [['google_calendar'], { ok: true, data: { total: 3, failed: 1, lastAt: '2026-12-06T10:00:00Z' } }, { ok: true, data: 1 }, null]);
  assert.deepEqual([list[1]!.invite, list[1]!.sources, list[1]!.items], [null, [], { ok: true, data: { total: 0, failed: 0, lastAt: null } }]);
});

test('a long intake is paged past 1000 rows, and the total stays exact', async () => {
  const many = Array.from({ length: 2500 }, (_, i) => ({ content_type: 'healthkit', processing_status: 'completed', created_at: new Date(NOW - i * 60_000).toISOString() }));
  const { db, calls } = fakeDb(world({ raw_content: (c) => (c.head ? { data: null, error: null, count: 2500 } : rowsOf(many.slice(c.range![0], c.range![1] + 1))) }));
  const page = await supabaseTesterReader({ db, now: () => NOW, report: () => undefined }).person(ALICE);
  assert.ok(page?.intake.ok);
  assert.equal(page.intake.data.total, 2500);
  assert.equal(page.intake.data.read, 2500);
  assert.deepEqual(calls.filter((c) => c.table === 'raw_content' && !c.head).map((c) => c.range), [[0, 999], [1000, 1999], [2000, 2999]]);
});

test('an unknown or malformed id is not a person', async () => {
  const { db, calls } = fakeDb(world());
  const reader = supabaseTesterReader({ db, now: () => NOW, report: () => undefined });
  assert.equal(await reader.person('33333333-3333-4333-8333-333333333333'), null);
  const before = calls.length;
  assert.equal(await reader.person("x' or 1=1"), null);
  assert.equal(calls.length, before, 'a malformed id never reaches the database');
});

test('intake counts by kind and by day over the last 30 days', () => {
  const s = summarizeIntake([
    { content_type: 'voice_recording', processing_status: 'completed', created_at: '2026-12-07T08:00:00Z' },
    { content_type: 'voice_recording', processing_status: 'processing', created_at: '2026-12-07T09:00:00Z' },
    { content_type: null, processing_status: null, created_at: '2026-09-01T00:00:00Z' },
  ], 3, NOW);
  assert.deepEqual(s.byType.map((r) => [r.type, r.total, r.done, r.waiting]), [['voice_recording', 2, 1, 1], ['unknown', 1, 0, 1]]);
  assert.equal(s.perDay.length, 30);
  assert.deepEqual(s.perDay.at(-1), { day: '2026-12-07', n: 2 });
  assert.equal(s.perDay.reduce((n, d) => n + d.n, 0), 2, 'older than 30 days is not in the bars');
  assert.equal(summarizeUsage([]).sessions, 0);
});

async function server(reader: TesterReader) {
  const app = express();
  mountAdmin(app, { secret: SECRET, publicDir: PUBLIC_DIR, testers: reader });
  const s = app.listen(0, '127.0.0.1');
  await new Promise<void>((resolve) => s.once('listening', () => resolve()));
  const base = `http://127.0.0.1:${(s.address() as AddressInfo).port}`;
  const get = (path: string, secret: string | null = SECRET) => fetch(`${base}${path}`, { headers: secret ? { 'x-admin-secret': secret } : {} });
  return { get, close: () => new Promise<void>((resolve) => s.close(() => resolve())) };
}

test('the testers API sits behind the admin secret and checks the id', async () => {
  const { db } = fakeDb(world());
  const v = await server(supabaseTesterReader({ db, now: () => NOW, report: () => undefined }));
  const error = console.error;
  console.error = () => undefined;
  try {
    assert.equal((await v.get('/admin/testers', null)).status, 403);
    assert.equal((await v.get('/admin/testers', 'wrong')).status, 403);
    assert.equal((await v.get(`/admin/testers/${ALICE}`, null)).status, 403);
    const list = await (await v.get('/admin/testers')).json() as { data: Array<{ userId: string }> };
    assert.deepEqual(list.data.map((p) => p.userId), [ALICE, BOB]);
    assert.equal((await v.get('/admin/testers/not-an-id')).status, 400);
    assert.equal((await v.get('/admin/testers/33333333-3333-4333-8333-333333333333')).status, 404);
    const one = await (await v.get(`/admin/testers/${ALICE}`)).json() as { data: { profile: { userId: string } } };
    assert.equal(one.data.profile.userId, ALICE);
    const page = await v.get('/dashboard/testers', null);
    assert.equal(page.status, 200);
    assert.match(await page.text(), /Information pipeline/);
  } finally {
    console.error = error;
    await v.close();
  }
});

test('the list answers a generic 500 when the base read fails, without the detail', async () => {
  const { db } = fakeDb(world({ users: () => ({ data: null, error: { code: 'XX000', message: 'secret detail' } }) }));
  const v = await server(supabaseTesterReader({ db, now: () => NOW, report: () => undefined }));
  const error = console.error;
  const logged: string[] = [];
  console.error = (line: string) => logged.push(line);
  try {
    const res = await v.get('/admin/testers');
    assert.equal(res.status, 500);
    assert.equal((await res.text()).includes('secret detail'), false);
    assert.equal(logged.join('\n').includes('secret detail'), false);
  } finally {
    console.error = error;
    await v.close();
  }
});

test('the page puts every value on as text, never as HTML', () => {
  const html = readFileSync(join(PUBLIC_DIR, 'testers.html'), 'utf8');
  assert.equal(/innerHTML|outerHTML|insertAdjacentHTML|document\.write/.test(html), false);
});
