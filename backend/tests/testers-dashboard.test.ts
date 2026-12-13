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
type RpcAnswer = (args: { p_user: string; p_since: string }) => QueryResult;
/** thread_spend_since for Alice: $2.40 in all, $0.40 since 30 days ago. */
const spendSince: RpcAnswer = (a) => ({ data: a.p_user === ALICE ? (Date.parse(a.p_since) >= NOW - 31 * 86_400_000 ? 0.4 : 2.4) : 0, error: null });

/** A recording stand-in for the supabase-js builder: every call is kept, and `answer` decides each result. */
function fakeDb(answer: Answer, rpc: RpcAnswer = spendSince) {
  const calls: Call[] = [];
  const rpcs: Array<{ p_user: string; p_since: string }> = [];
  const db: TesterDb = {
    rpc: (_fn, args) => { rpcs.push(args); return Promise.resolve(rpc(args)); },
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
  return { db, calls, rpcs };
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
    invites: (c) => {
      if (filterOf(c, 'owner_user_id')) return rowsOf([]);
      const used = [{ kind: 'founder', owner_user_id: null, used_by_user_id: ALICE, used_at: '2026-12-01T00:00:00Z' }];
      const who = filterOf(c, 'used_by_user_id');
      return rowsOf(who ? used.filter((i) => i.used_by_user_id === who) : used);
    },
    devices: (c) => rowsOf([{ user_id: ALICE, app_version: '1.0 (2612051800)', last_seen_at: '2026-12-06T00:00:00Z' }].filter((d) => !filterOf(c, 'user_id') || d.user_id === filterOf(c, 'user_id'))),
    integration_connections: (c) => {
      const all = [{ id: 'c1', user_id: ALICE, provider_id: 'google_calendar', collection_mode: 'oauth_api', status: 'connected', connected_at: '2026-12-02T00:00:00Z' }];
      return filterOf(c, 'user_id') ? mine(c, all) : rowsOf(all);
    },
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
const EXCERPT = 'I keep planning at 1 AM and then hating myself at 7';
const BRAIN = {
  builtAt: '2026-12-06T00:00:00Z',
  slots: {
    live_tensions: { slot: 'live_tensions', populated: true, items: [{
      kind: 'fact', id: '44444444-4444-4444-8444-444444444444', text: 'Says sleep matters, but plans after 1 AM.',
      sources: [{ kind: 'entry', id: '55555555-5555-4555-8555-555555555555', contentType: 'text_entry', at: '2026-12-05T01:00:00Z', excerpt: EXCERPT }],
    }] },
  },
};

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
  // Only the probe for whether usage_events exists reads no person's rows.
  for (const c of calls) {
    if (c.table === 'usage_events' && !filterOf(c, 'user_id')) continue;
    const scope = filterOf(c, 'user_id') ?? filterOf(c, 'id') ?? filterOf(c, 'owner_user_id') ?? filterOf(c, 'used_by_user_id') ?? filterOf(c, 'connection_id');
    assert.ok(scope === ALICE || (c.table === 'integration_sync_states' && scope === 'c1'), `${c.table} is not scoped: ${JSON.stringify(c.filters)}`);
  }
});

test('the person page reads each stage of the pipeline', async () => {
  const { db } = fakeDb(world());
  const page = await supabaseTesterReader({ db, agent: portraitAgent(BRAIN), now: () => NOW, report: () => undefined, showContent: true }).person(ALICE);
  assert.ok(page);
  assert.equal(page.profile.name, 'Alice');
  assert.deepEqual(page.profile.invite, { kind: 'founder', usedAt: '2026-12-01T00:00:00Z', fromUserId: null });
  assert.equal(page.profile.appVersion, '1.0 (2612051800)');
  assert.deepEqual(page.sources.ok && page.sources.data.map((s) => [s.provider, s.status, s.sync]), [['google_calendar', 'connected', { ok: true, data: { lastSuccessAt: '2026-12-06T00:00:00Z', failuresInARow: 0 } }]]);
  assert.deepEqual(page.profile.unread, []);
  assert.ok(page.intake.ok);
  assert.equal(page.intake.data.total, 3);
  assert.deepEqual(page.intake.data.byType.map((r) => [r.type, r.total, r.done, r.waiting, r.failed]), [['text_entry', 2, 1, 0, 1], ['google_calendar', 1, 0, 1, 0]]);
  assert.deepEqual(page.learned.ok && page.learned.data, { facts: { active: 2, superseded: 1 }, answers: 2, guesses: { confirmed: 1 }, patterns: [{ label: 'Plans late at night', status: 'live' }] });
  assert.deepEqual(page.goals.ok && page.goals.data.map((g) => [g.title, g.status]), [['Ship Kitchen Table', 'active']]);
  assert.deepEqual(page.understanding.ok && page.understanding.data, { version: 4, at: '2026-12-06T00:00:00Z' });
  assert.ok(page.portrait.ok);
  assert.equal(page.portrait.data.empty.length, 6);
  assert.deepEqual(page.portrait.data.sections.map((x) => [x.slot, x.lines.map((l) => [l.text, l.evidence.map((e) => e.excerpt)])]),
    [['tensions', [['Says sleep matters, but plans after 1 AM.', ['']]]]]);
  assert.deepEqual(page.gaveBack.ok && page.gaveBack.data.briefs, { ok: true, data: [{ date: '2026-12-06', kind: 'brief', audio: 'ready' }] });
  assert.deepEqual(page.spend, { ok: true, data: { last30Usd: 0.4, totalUsd: 2.4, ledgerByKind: { brief: 0.4, episode: 1 }, ledgerRows: 2, ledgerCapped: false } });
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
  const page = await supabaseTesterReader({ db, now: () => NOW, report: () => undefined, showContent: true }).person(ALICE);
  assert.deepEqual(page?.goals.ok && page.goals.data.map((g) => [g.title, g.status, g.description]), [['Run a marathon', 'inactive', 'by May']]);
  assert.deepEqual(page?.portrait, { ok: false, error: 'read failed' });
});

test('usage shows once usage_events exists', async () => {
  const { db } = fakeDb(world({
    usage_events: (c) => (!filterOf(c, 'user_id') ? rowsOf([{ id: 1 }]) : rowsOf(filterOf(c, 'user_id') === ALICE ? [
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

test('cost totals come from the SQL sum over all three spend sources, for this person, with no row cap', async () => {
  const { db, rpcs } = fakeDb(world());
  const page = await supabaseTesterReader({ db, now: () => NOW, report: () => undefined }).person(ALICE);
  assert.deepEqual(rpcs.map((r) => r.p_user), [ALICE, ALICE]);
  assert.deepEqual(rpcs.map((r) => r.p_since).sort(), ['1970-01-01T00:00:00.000Z', new Date(NOW - 30 * 86_400_000).toISOString()]);
  assert.ok(page?.spend.ok);
  const failing = fakeDb(world(), () => ({ data: null, error: { code: '42883' } }));
  const p2 = await supabaseTesterReader({ db: failing.db, now: () => NOW, report: () => undefined }).person(ALICE);
  assert.deepEqual(p2?.spend, { ok: false, error: 'thread_spend_since: 42883' });
});

test('a failed sync-state or brief read shows as failed, never as zero failures or no briefs', async () => {
  const { db } = fakeDb(world({ integration_sync_states: () => missing('42501'), daily_briefs: () => missing('42P01') }));
  const page = await supabaseTesterReader({ db, now: () => NOW, report: () => undefined }).person(ALICE);
  assert.ok(page?.sources.ok);
  assert.deepEqual(page.sources.data[0]!.sync, { ok: false, error: 'integration_sync_states: 42501' });
  assert.ok(page.gaveBack.ok);
  assert.deepEqual(page.gaveBack.data.briefs, { ok: false, error: 'daily_briefs: 42P01' });
});

test('the people list pages past 1000 accounts, and a failed devices read is named, not hidden', async () => {
  const many = Array.from({ length: 1500 }, (_, i) => ({ id: `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`, email: null, first_name: null, access: null, created_at: '2026-12-01T00:00:00Z' }));
  const { db, calls } = fakeDb(world({
    users: (c) => rowsOf(many.slice(c.range![0], c.range![1] + 1)),
    devices: () => missing('42501'),
    raw_content: () => ({ data: [], error: null, count: 0 }),
    goals: () => ({ data: [], error: null, count: 0 }),
  }));
  const list = await supabaseTesterReader({ db, now: () => NOW, report: () => undefined }).list();
  assert.equal(list.length, 1500);
  assert.deepEqual(calls.filter((c) => c.table === 'users').map((c) => c.range), [[0, 999], [1000, 1999]]);
  assert.deepEqual(list[0]!.unread, ['devices']);
});

test('the person answer never carries a portrait excerpt, is not cached, and leaves a content-free trace', async () => {
  const { db } = fakeDb(world());
  const v = await server(supabaseTesterReader({ db, agent: portraitAgent(BRAIN), now: () => NOW, report: () => undefined, showContent: true }));
  const log = console.log;
  const logged: string[] = [];
  console.log = (line: string) => logged.push(line);
  try {
    const res = await v.get(`/admin/testers/${ALICE}`);
    const body = await res.text();
    assert.equal(res.status, 200);
    assert.ok(body.includes('Says sleep matters'), 'the portrait line is there');
    assert.equal(body.includes(EXCERPT), false, 'the excerpt is not');
    assert.equal(res.headers.get('cache-control'), 'no-store');
    assert.equal((await v.get('/admin/testers')).headers.get('cache-control'), 'no-store');
    assert.deepEqual(logged, [`[admin] testers person page opened user=${ALICE}`]);
  } finally {
    console.log = log;
    await v.close();
  }
});

test('an empty usage_events table (048 applied, flag still off) keeps usage off, and the probe never counts', async () => {
  const { db, calls } = fakeDb(world({ usage_events: () => rowsOf([]) }));
  const page = await supabaseTesterReader({ db, now: () => NOW, report: () => undefined }).person(ALICE);
  assert.equal(page?.usage, null);
  const probes = calls.filter((c) => c.table === 'usage_events');
  assert.equal(probes.length, 1);
  assert.equal(probes[0]!.head, false);
});

test('by default the person answer carries counts but no goal, pattern, portrait or episode text', async () => {
  const { db } = fakeDb(world());
  const page = await supabaseTesterReader({ db, agent: portraitAgent(BRAIN), now: () => NOW, report: () => undefined }).person(ALICE);
  assert.ok(page);
  assert.equal(page.contentHidden, true);
  const body = JSON.stringify(page);
  assert.equal(body.includes('Says sleep matters'), false);
  assert.equal(body.includes(EXCERPT), false);
  if (page.goals.ok) for (const g of page.goals.data) { assert.equal(g.title, ''); assert.equal(g.description, null); }
  if (page.learned.ok) for (const x of page.learned.data.patterns) assert.equal(x.label, '');
  if (page.gaveBack.ok) for (const e of page.gaveBack.data.episodes) assert.equal(e.title, '');
  assert.ok(page.goals.ok && page.goals.data.length > 0, 'goals are still counted');
  assert.ok(page.portrait.ok && page.portrait.data.sections.some((s) => s.lines.length > 0), 'portrait lines are still counted');
});
