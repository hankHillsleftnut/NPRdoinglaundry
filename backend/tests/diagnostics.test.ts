/**
 * DG.1: POST /v2/diagnostics over HTTP on the real app (harness), with the
 * table and bucket in memory, and the door suite.
 */
import assert from 'node:assert/strict';
import { gzipSync } from 'node:zlib';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { DiagnosticsReport } from '../src/diagnostics/schema.js';
import { DIAGNOSTIC_CONTROLS, DIAGNOSTIC_FAILURES, DIAGNOSTIC_SCREENS, DIAGNOSTIC_SHEETS, V2_ROUTE_TEMPLATES } from '../src/diagnostics/ids.js';
import { createDiagnosticsStore, newReference, REPORT_TTL_DAYS, type DiagnosticsBackend } from '../src/diagnostics/store.js';
import { REFERENCE_CONSTRAINT } from '../src/diagnostics/supabase-backend.js';
import { asServiceRole, freshDatabase, insertUser } from './support/database.js';
import { doorSuite } from './support/door-suite.js';
import { startHarness, type Harness } from './support/harness.js';
import { memoryDiagnostics } from './support/memory-diagnostics.js';

const FIXTURES = join(__dirname, '..', '..', 'docs', 'team', 'contracts', 'fixtures', '00');
const fixture = (name: string) => JSON.parse(readFileSync(join(FIXTURES, name), 'utf8')) as Record<string, unknown>;
const ALICE = '11111111-1111-4111-8111-111111111111';
const BOB = '22222222-2222-4222-8222-222222222222';
const WORDS = 'went for a walk with sam and talked about the move';

/** Deterministic references: r-0000, r-0001, … */
function counterPick() {
  let n = 0;
  return () => (n++ % 4 === 3 ? Math.floor(n / 4) % 32 : 0);
}

async function harness() {
  const mem = memoryDiagnostics();
  const store = createDiagnosticsStore(mem.backend, counterPick());
  const h = await startHarness({ diagnostics: store });
  // Every send carries the report id as its Idempotency-Key, as the app does; a test overrides it.
  const keyOf = (body: unknown) => {
    const id = typeof body === 'object' && body !== null ? (body as { reportId?: unknown }).reportId : undefined;
    const key: Record<string, string> = typeof id === 'string' ? { 'Idempotency-Key': id } : {};
    return key;
  };
  const send = (user: string, body: unknown, headers: Record<string, string> = {}) =>
    h.request('POST', '/v2/diagnostics', body, { Authorization: `Bearer ${h.asUser(user)}`, ...keyOf(body), ...headers });
  return { h, mem, store, send };
}

const report = (over: Record<string, unknown> = {}) => ({ ...fixture('diagnostics.request.json'), ...over });
const code = (body: unknown) => (body as { error?: { code?: string } }).error?.code;

test('the request fixtures are valid reports, and the response fixture is the answer', async () => {
  assert.equal(DiagnosticsReport.safeParse(fixture('diagnostics.request.json')).success, true);
  assert.equal(DiagnosticsReport.safeParse(fixture('diagnostics.request.minimal.json')).success, true);
  const { h, send } = await harness();
  try {
    const res = await send(ALICE, fixture('diagnostics.request.json'));
    assert.equal(res.status, 200);
    assert.match((res.body as { data: { reference: string } }).data.reference, /^r-[0-9A-HJKMNP-TV-Z]{4}$/);
    assert.deepEqual(Object.keys((res.body as { data: object }).data), Object.keys((fixture('diagnostics.response.json').data as object)));
  } finally {
    await h.close();
  }
});

test('a report is stored under the sender, with counts, kept 30 days', async () => {
  const { h, mem, send } = await harness();
  try {
    await send(ALICE, report());
    const [row] = [...mem.rows.values()];
    assert.equal(row!.user_id, ALICE);
    assert.equal(row!.storage_path, `${ALICE}/${report().reportId}.json`);
    assert.deepEqual(row!.counts, { events: 5, requests: 2, failures: 1, crashes: 0, nulledEnvironment: 0, hasNote: true });
    assert.equal(Date.parse(row!.expires_at) - Date.parse(row!.created_at), REPORT_TTL_DAYS * 86_400_000);
    assert.deepEqual(JSON.parse(mem.files.get(row!.storage_path)!), report());
  } finally {
    await h.close();
  }
});

test('a retry stores one report and returns the same reference', async () => {
  const { h, mem, send } = await harness();
  try {
    const key = { 'Idempotency-Key': String(report().reportId) };
    const [a, b] = await Promise.all([send(ALICE, report(), key), send(ALICE, report(), key)]);
    const c = await send(ALICE, report(), key);
    const refs = [a, b, c].map((r) => (r.body as { data: { reference: string } }).data.reference);
    assert.equal(new Set(refs).size, 1);
    assert.equal(mem.rows.size, 1);
  } finally {
    await h.close();
  }
});

test("the same report id with another body, or from another person, is refused", async () => {
  const { h, mem, send } = await harness();
  try {
    await send(ALICE, report());
    const changed = await send(ALICE, report({ note: 'something else' }));
    assert.equal(changed.status, 409);
    assert.equal(code(changed.body), 'idempotency_mismatch');
    const bob = await send(BOB, report());
    assert.equal(bob.status, 409, "Bob can't reuse Alice's report id");
    assert.equal(mem.rows.size, 1);
    assert.equal([...mem.rows.values()][0]!.user_id, ALICE);
  } finally {
    await h.close();
  }
});

test('two people sending reports each get their own, under their own id', async () => {
  const { h, mem, send } = await harness();
  try {
    await send(ALICE, report());
    await send(BOB, report({ reportId: '00000000-0000-4000-8000-0000000000e1' }));
    assert.deepEqual([...mem.rows.values()].map((r) => r.user_id).sort(), [ALICE, BOB].sort());
    for (const r of mem.rows.values()) assert.ok(r.storage_path.startsWith(`${r.user_id}/`));
  } finally {
    await h.close();
  }
});

/** Every place a string can sit in a report, outside the note. */
const STRING_PATHS: Array<(r: Record<string, any>) => void> = [
  (r) => { r.events[1].screen = WORDS; },
  (r) => { r.events[2].control = WORDS; },
  (r) => { r.events[0].sheet = WORDS; },
  (r) => { r.events[3].itemId = WORDS; },
  (r) => { r.network[0].route = `/v2/entries/${WORDS}`; },
  (r) => { r.network[0].route = '/v2/entries/00000000-0000-4000-8000-000000000123'; },
  (r) => { r.network[1].code = WORDS; },
  (r) => { r.failures[0].code = WORDS; },
  (r) => { r.failures[0].screen = WORDS; },
  (r) => { r.performance.hitchRates[0].screen = WORDS; },
  (r) => { r.outbox.lastFailureCodes = [WORDS]; },
  (r) => { r.events[0].text = WORDS; },
  (r) => { r.environment.email = 'sam@example.com'; },
  (r) => { r.searchQuery = WORDS; },
  // Slugs that read as words: a pattern would pass them, the closed lists don't.
  (r) => { r.network[0].route = '/v2/search/divorce-lawyer'; },
  (r) => { r.network[0].route = '/v2/entries/call-mom'; },
  (r) => { r.events[2].control = 'call_mom'; },
  (r) => { r.events[1].screen = 'divorce_lawyer'; },
  (r) => { r.events[0].sheet = 'mom.birthday'; },
  (r) => { r.failures[0].code = 'call_mom'; },
  (r) => { r.failures[0].screen = 'call_mom'; },
  (r) => { r.performance.hitchRates[0].screen = 'call_mom'; },
  (r) => { r.account.access = 'sam'; },
  (r) => { r.account.email = 'sam@example.com'; },
];

test('no free text gets in anywhere except the labelled note', async () => {
  for (const [i, put] of STRING_PATHS.entries()) {
    const r = structuredClone(report()) as Record<string, any>;
    put(r);
    assert.equal(DiagnosticsReport.safeParse(r).success, false, `place ${i}`);
  }
  assert.equal(DiagnosticsReport.safeParse(report({ note: WORDS })).success, true, 'the note is the one place for words');
  assert.equal(DiagnosticsReport.safeParse(report({ note: 'x'.repeat(1001) })).success, false, 'and it has a cap');
});

test('the report has exactly the agreed fields', () => {
  assert.deepEqual(Object.keys(DiagnosticsReport.shape).sort(), Object.keys(fixture('diagnostics.request.json')).sort());
  assert.deepEqual(Object.keys(DiagnosticsReport.shape).sort(),
    ['account', 'crashes', 'createdAt', 'environment', 'events', 'failures', 'network', 'note', 'outbox', 'performance', 'reportId']);
});

test('the door refuses words in a report, a key that is not the report id, and anything over 2 MB', async () => {
  const { h, mem, send } = await harness();
  try {
    assert.equal((await send(ALICE, report(), { 'Idempotency-Key': '' })).status, 400, 'an empty key');
    const bad = structuredClone(report()) as Record<string, any>;
    bad.events[1].screen = WORDS;
    const words = await send(ALICE, bad);
    assert.equal(words.status, 400);
    assert.equal(JSON.stringify(words.body).includes('walk'), false, 'nothing is echoed back');
    assert.equal((await send(ALICE, report(), { 'Idempotency-Key': '00000000-0000-4000-8000-000000000999' })).status, 400);
    const huge = report({ events: Array.from({ length: 2000 }, () => ({ t: '2026-10-22T09:20:00.000Z', kind: 'app_foreground' })), note: 'x'.repeat(1000) });
    const padded = JSON.stringify(huge) + ' '.repeat(2 * 1024 * 1024);
    assert.equal((await send(ALICE, padded)).status, 400);
    assert.equal(mem.rows.size, 0);
  } finally {
    await h.close();
  }
});

test('a gzip-compressed report is accepted', async () => {
  const { h, mem } = await harness();
  try {
    const res = await fetch(`${h.url}/v2/diagnostics`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json', 'Content-Encoding': 'gzip', Authorization: `Bearer ${h.asUser(ALICE)}`,
        'Idempotency-Key': String(report().reportId),
      },
      body: gzipSync(JSON.stringify(report())),
    });
    assert.equal(res.status, 200);
    assert.equal(mem.rows.size, 1);
  } finally {
    await h.close();
  }
});

test('the door log records the size and counts, never the report', async () => {
  const { h, send } = await harness();
  try {
    await send(ALICE, report());
    const all = h.logLines.join('\n');
    assert.equal(all.includes('brief stopped'), false);
    assert.equal(all.includes('journal'), false);
    const line = h.logLines.map((l) => JSON.parse(l) as Record<string, unknown>).find((l) => l.door === 'diagnostics.create')!;
    assert.equal(line.sizeBytes, Buffer.byteLength(JSON.stringify(DiagnosticsReport.parse(report())), 'utf8'));
    assert.deepEqual([line.events, line.requests, line.failures, line.crashes, line.nulledFields], [5, 2, 1, 0, 0]);
  } finally {
    await h.close();
  }
});

test('expired reports are deleted, bundle and row, and newer ones stay', async () => {
  const mem = memoryDiagnostics();
  const store = createDiagnosticsStore(mem.backend, counterPick());
  const T0 = Date.parse('2026-10-01T00:00:00.000Z');
  const parsed = DiagnosticsReport.parse(report());
  await store.save(ALICE, parsed, T0);
  await store.save(ALICE, { ...parsed, reportId: '00000000-0000-4000-8000-0000000000f1' }, T0 + 20 * 86_400_000);
  assert.equal(await store.purgeExpired(T0 + 31 * 86_400_000), 1);
  assert.equal(mem.rows.size, 1);
  assert.equal(mem.files.size, 1);
  assert.equal(await store.purgeExpired(T0 + 31 * 86_400_000), 0);
});

test("deleting a person's diagnostics removes their bundles and rows, and nobody else's", async () => {
  const mem = memoryDiagnostics();
  const store = createDiagnosticsStore(mem.backend, counterPick());
  const parsed = DiagnosticsReport.parse(report());
  await store.save(ALICE, parsed, 0);
  await store.save(BOB, { ...parsed, reportId: '00000000-0000-4000-8000-0000000000f2' }, 0);
  assert.equal(await store.deleteFor(ALICE), 1);
  assert.deepEqual([...mem.rows.values()].map((r) => r.user_id), [BOB]);
  assert.equal(mem.files.size, 1);
});

test('a reference already in use is drawn again', async () => {
  const mem = memoryDiagnostics();
  const picks = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1];
  const store = createDiagnosticsStore(mem.backend, () => picks.shift() ?? 2);
  const parsed = DiagnosticsReport.parse(report());
  const first = await store.save(ALICE, parsed, 0);
  const second = await store.save(ALICE, { ...parsed, reportId: '00000000-0000-4000-8000-0000000000f3' }, 0);
  assert.deepEqual([first.outcome, second.outcome], ['stored', 'stored']);
  assert.deepEqual([(first as { reference: string }).reference, (second as { reference: string }).reference], ['r-0000', 'r-1111']);
  assert.match(newReference(), /^r-[0-9A-HJKMNP-TV-Z]{4}$/);
});

doorSuite({
  method: 'POST',
  path: '/v2/diagnostics',
  // A waitlisted tester can still send a report (diagnostics.md).
  openToWaitlisted: true,
  headers: { 'Idempotency-Key': String(report().reportId) },
  bucket: 'write',
  validBody: report(),
  invalid: { body: { ...report(), extra: true } },
  expect: () => ({ reference: 'r-0000' }),
  diagnostics: () => createDiagnosticsStore(memoryDiagnostics().backend, () => 0),
});

test('the purge runs at start and every six hours, and a failed run is reported, not fatal', async () => {
  const { startDiagnosticsPurge, PURGE_EVERY_MS } = await import('../src/diagnostics/purge.js');
  let runs = 0;
  const reported: unknown[] = [];
  let tick: () => void = () => undefined;
  let interval = 0;
  const stop = startDiagnosticsPurge(
    { purgeExpired: async () => { runs++; if (runs === 2) throw new Error('storage down'); return 0; } },
    { now: () => 0, report: (e) => reported.push(e), every: (run, ms) => { tick = run; interval = ms; return () => undefined; } },
  );
  await new Promise((r) => setImmediate(r));
  assert.equal(runs, 1, 'once at start');
  assert.equal(interval, PURGE_EVERY_MS);
  tick();
  await new Promise((r) => setImmediate(r));
  assert.equal(reported.length, 1);
  tick();
  await new Promise((r) => setImmediate(r));
  assert.equal(runs, 3, 'and it keeps going');
  stop();
});

test('storage and database errors surface as codes only', async () => {
  const { supabaseDiagnosticsBackend } = await import('../src/diagnostics/supabase-backend.js');
  const failing = {
    from: () => ({ select: () => ({ eq: () => ({ maybeSingle: async () => ({ data: null, error: { code: '42P01', message: `relation "x" (${WORDS})` } }) }) }) }),
    storage: { from: () => ({ upload: async () => ({ error: { statusCode: '500', message: WORDS } }) }) },
  };
  const backend = supabaseDiagnosticsBackend(failing as never);
  await assert.rejects(backend.findById('id'), (e: unknown) => e instanceof Error && e.message === 'diagnostics lookup failed (42P01)');
  await assert.rejects(backend.upload('p', '{}'), (e: unknown) => e instanceof Error && e.message === 'diagnostics upload failed (500)');
});

test('the closed lists are the contract fixture exactly, so the app records from the same lists', () => {
  assert.deepEqual(fixture('diagnostics.ids.json'), {
    routes: [...V2_ROUTE_TEMPLATES],
    screens: [...DIAGNOSTIC_SCREENS],
    sheets: [...DIAGNOSTIC_SHEETS],
    controls: [...DIAGNOSTIC_CONTROLS],
    failures: [...DIAGNOSTIC_FAILURES],
  });
});

/**
 * Routes contracts 04-07 name that have no door and no app caller yet
 * (DG.ids-00). Each leaves this list for V2_ROUTE_TEMPLATES, the fixture and
 * the app's `Diagnostics.Route` in the bite that builds its door; a route
 * named in a contract and on neither list fails the test below.
 */
const NOT_YET_BUILT = [
  // 04-goals.md
  '/v2/goals/:id',
  '/v2/goals/:id/did/:itemId/remove',
  '/v2/goals/checkins',
  '/v2/goals/ended',
  '/v2/goals/questions/:id',
  // 05-you.md
  '/v2/you/map',
  '/v2/you/questions',
  '/v2/you/questions/:id',
  // 06-settings.md
  '/v2/account/data',
  '/v2/account/export',
  '/v2/account/export/latest',
  '/v2/settings',
  '/v2/settings/ambient',
  '/v2/settings/brief',
  '/v2/settings/learned',
  '/v2/settings/notifications',
  '/v2/settings/straightness',
  '/v2/settings/voice',
  '/v2/settings/voice/samples/:persona',
  '/v2/sources/:id',
  '/v2/sources/:id/data',
  '/v2/sources/:id/sync',
  // 07-outside.md
  '/v2/episodes', // 07 §5.3 names GET /v2/episodes; contract 03 serves the library at /v2/podcasts (a contract fix, not a door)
  '/v2/notifications/:id/content',
  '/v2/notifications/preferences',
  '/v2/notifications/token',
  '/v2/shares/preview',
];

const CONTRACT_FILES = ['00-platform.md', '01-first-run.md', '02-journal.md', '03-podcasts.md', '04-goals.md', '05-you.md', '06-settings.md', '07-outside.md'];

test('the route list plus the not-yet-built list is every /v2 route contracts 00-07 name, each a template', () => {
  const CONTRACTS = join(__dirname, '..', '..', 'docs', 'team', 'contracts');
  const named = new Set<string>();
  for (const file of CONTRACT_FILES) {
    const text = readFileSync(join(CONTRACTS, file), 'utf8');
    // `/v2/you/…` in a contract is a prefix, not a route: a match followed by an ellipsis is skipped whole.
    for (const m of text.matchAll(/\/v2\/[A-Za-z0-9/:_.-]*[A-Za-z0-9](\/?…)?/g)) if (!m[0].includes('…')) named.add(m[0]);
  }
  named.delete('/v2/auth'); // the router's mount point, not a route
  const listed = new Set<string>(V2_ROUTE_TEMPLATES);
  for (const route of NOT_YET_BUILT) assert.ok(!listed.has(route), `${route} is built: take it off NOT_YET_BUILT`);
  assert.deepEqual([...listed, ...NOT_YET_BUILT].sort(), [...named].sort(), 'a route named in a contract is listed or explicitly not yet built');
  assert.ok(listed.has('/v2/account'), 'the account door is reportable (DG.ids-00)');
  for (const route of [...V2_ROUTE_TEMPLATES, ...NOT_YET_BUILT]) {
    for (const segment of route.split('/').slice(2)) assert.match(segment, /^(:[a-z][A-Za-z]*|[a-z][a-z-]*)$/, route); // `:claimId` is camelCase
  }
});

test('no contract 00-03 names an episode jobs door and the closed list has none', () => {
  // CT.03-first: first-episode status comes from `GET /v2/podcasts` `upcoming`; the jobs doors move to a later door.
  const CONTRACTS = join(__dirname, '..', '..', 'docs', 'team', 'contracts');
  for (const file of CONTRACT_FILES.filter((f) => /^0[0-3]-/.test(f))) {
    const text = readFileSync(join(CONTRACTS, file), 'utf8');
    assert.doesNotMatch(text, /\/v2\/episodes\/jobs/, `${file} names an episode jobs door`);
  }
  for (const route of V2_ROUTE_TEMPLATES) assert.ok(!route.startsWith('/v2/episodes/jobs'), `${route} is on the closed list`);
});

/** A backend whose next uploads fail, to prove the order of the writes. */
function failingUploads(n: number) {
  const mem = memoryDiagnostics();
  let failures = n;
  const backend: DiagnosticsBackend = {
    ...mem.backend,
    async upload(path, body) {
      if (failures > 0) { failures--; throw new Error('storage down'); }
      return mem.backend.upload(path, body);
    },
  };
  return { mem, backend };
}

test('a failed upload leaves no row and no file, and the retry stores the report', async () => {
  const { mem, backend } = failingUploads(1);
  const store = createDiagnosticsStore(backend, counterPick());
  const parsed = DiagnosticsReport.parse(report());
  await assert.rejects(store.save(ALICE, parsed, 0), /storage down/);
  assert.equal(mem.rows.size, 0, 'the row is taken back out');
  assert.equal(mem.files.size, 0);
  const again = await store.save(ALICE, parsed, 0);
  assert.equal(again.outcome, 'stored');
  assert.equal(mem.rows.size, 1);
  assert.equal(mem.files.size, 1);
});

test('the row is written before the bundle, so no stored file is ever without a row', async () => {
  const mem = memoryDiagnostics();
  const order: string[] = [];
  const backend: DiagnosticsBackend = {
    ...mem.backend,
    async insert(row) { order.push('row'); return mem.backend.insert(row); },
    async upload(path, body) { order.push('file'); assert.equal(mem.rows.size, 1, 'the row exists first'); return mem.backend.upload(path, body); },
  };
  await createDiagnosticsStore(backend, counterPick()).save(ALICE, DiagnosticsReport.parse(report()), 0);
  assert.deepEqual(order, ['row', 'file']);
});

test('a retry of a report whose file went missing writes the file again', async () => {
  const mem = memoryDiagnostics();
  const backend: DiagnosticsBackend = { ...mem.backend, async deleteRows() { throw new Error('database down'); } };
  const parsed = DiagnosticsReport.parse(report());
  // The upload fails and the row can't be removed either: a row with no file.
  const broken = createDiagnosticsStore({ ...backend, async upload() { throw new Error('storage down'); } }, counterPick());
  await assert.rejects(broken.save(ALICE, parsed, 0), /storage down/, 'the upload error, not the cleanup error');
  assert.equal(mem.rows.size, 1);
  assert.equal(mem.files.size, 0);
  const replay = await createDiagnosticsStore(backend, counterPick()).save(ALICE, parsed, 0);
  assert.equal(replay.outcome, 'replayed');
  assert.equal(mem.files.size, 1, 'the report is complete again');
});

test('a send that loses a race to a send whose upload failed is an error, never a mismatch', async () => {
  const mem = memoryDiagnostics();
  // findById misses (the other send hasn't inserted yet), then insert clashes on the id,
  // then the other send takes its row back out: the winner is gone.
  const backend: DiagnosticsBackend = { ...mem.backend, async findById() { return null; }, async insert() { return { conflict: 'id' }; } };
  await assert.rejects(createDiagnosticsStore(backend, counterPick()).save(ALICE, DiagnosticsReport.parse(report()), 0), /racing send/);
});

test('five reference clashes in a row are an error, not an endless loop', async () => {
  const mem = memoryDiagnostics();
  let inserts = 0;
  const backend: DiagnosticsBackend = { ...mem.backend, async insert() { inserts++; return { conflict: 'reference' }; } };
  await assert.rejects(createDiagnosticsStore(backend, counterPick()).save(ALICE, DiagnosticsReport.parse(report()), 0), /no free reference/);
  assert.equal(inserts, 5);
  assert.equal(mem.files.size, 0, 'nothing uploaded without a row');
});

test('the real backend tells a reference clash from an id clash by the constraint name', async () => {
  const { supabaseDiagnosticsBackend } = await import('../src/diagnostics/supabase-backend.js');
  const clash = (message: string) => supabaseDiagnosticsBackend({
    from: () => ({ insert: async () => ({ error: { code: '23505', message } }) }),
  } as never);
  const row = {} as never;
  assert.deepEqual(await clash(`duplicate key value violates unique constraint "${REFERENCE_CONSTRAINT}"`).insert(row), { conflict: 'reference' });
  assert.deepEqual(await clash('duplicate key value violates unique constraint "diagnostic_reports_pkey"').insert(row), { conflict: 'id' });
});

test('migration 019 on a real Postgres: the reference constraint has the name the backend reads, and the bucket is private', async () => {
  const db = await freshDatabase();
  try {
    const userId = await insertUser(db);
    const row = (id: string) => [id, userId, 'r-7KQ2', 'h', `${userId}/${id}.json`, 10, '2026-11-21T00:00:00Z'];
    const insert = `INSERT INTO diagnostic_reports (id, user_id, reference, body_hash, storage_path, size_bytes, expires_at)
                    VALUES ($1, $2, $3, $4, $5, $6, $7)`;
    await asServiceRole(db, async () => {
      await db.query(insert, row('00000000-0000-4000-8000-0000000000a1'));
      await assert.rejects(db.query(insert, row('00000000-0000-4000-8000-0000000000a2')),
        (e: unknown) => e instanceof Error && e.message.includes(REFERENCE_CONSTRAINT));
    });
    const { rows } = await db.query<{ public: boolean }>(`SELECT public FROM storage.buckets WHERE id = 'diagnostics'`);
    assert.deepEqual(rows, [{ public: false }]);
    await db.exec('SET ROLE anon');
    try {
      await assert.rejects(db.query('SELECT id FROM diagnostic_reports'), 'closed to anon');
    } finally {
      await db.exec('RESET ROLE');
    }
  } finally {
    await db.close();
  }
});

test('a missing Idempotency-Key is invalid_request, as on every write door', async () => {
  const { h, mem } = await harness();
  try {
    const res = await h.request('POST', '/v2/diagnostics', report(), { Authorization: `Bearer ${h.asUser(ALICE)}` });
    assert.equal(res.status, 400);
    assert.equal(code(res.body), 'invalid_request');
    assert.equal(mem.rows.size, 0);
  } finally {
    await h.close();
  }
});

test('the phone\'s real form passes: uppercase reportId in the body, lowercase key in the header', async () => {
  const { h, mem, send } = await harness();
  try {
    // An id with hex letters, so the two spellings really differ (the fixture's id is all digits).
    const id = '0000abcd-0000-4000-8000-00000000beef';
    const res = await send(ALICE, report({ reportId: id.toUpperCase() }), { 'Idempotency-Key': id });
    assert.equal(res.status, 200);
    assert.equal(mem.rows.size, 1);
  } finally {
    await h.close();
  }
});

test('a malformed environment field is stored as null, never refuses the report, and is counted in the log', async () => {
  const { h, mem, send } = await harness();
  try {
    const r = structuredClone(report()) as Record<string, any>;
    r.environment.locale = 'zh-Hans_CN@calendar=chinese';
    r.environment.deviceModel = WORDS;
    r.environment.dynamicType = 'enormous';
    delete r.environment.timeZone;
    const res = await send(ALICE, r);
    assert.equal(res.status, 200);
    const stored = JSON.parse([...mem.files.values()][0]!) as { environment: Record<string, unknown> };
    assert.deepEqual(
      [stored.environment.locale, stored.environment.deviceModel, stored.environment.dynamicType, stored.environment.timeZone],
      [null, null, null, null],
    );
    assert.equal(JSON.stringify(stored).includes('walk'), false, 'the words are dropped, not kept');
    assert.equal(stored.environment.appVersion, '1.0', 'good fields stay');
    const line = h.logLines.map((l) => JSON.parse(l) as Record<string, unknown>).find((l) => l.door === 'diagnostics.create')!;
    assert.equal(line.nulledFields, 4);
    const extra = structuredClone(report()) as Record<string, any>;
    extra.environment.email = 'sam@example.com';
    assert.equal((await send(ALICE, { ...extra, reportId: '00000000-0000-4000-8000-0000000000c1' })).status, 400, 'an unknown field is still refused');
  } finally {
    await h.close();
  }
});

test('a failure with no screen is a background failure; a request with no retries count is zero retries', () => {
  const r = structuredClone(report()) as Record<string, any>;
  delete r.failures[0].screen;
  delete r.network[0].retries;
  delete r.network[0].idempotency;
  const parsed = DiagnosticsReport.safeParse(r);
  assert.equal(parsed.success, true);
});

test('every timestamp is UTC with a Z; an offset is refused', () => {
  for (const put of [
    (r: Record<string, any>) => { r.createdAt = '2026-10-22T09:30:00.000+02:00'; },
    (r: Record<string, any>) => { r.events[0].t = '2026-10-22T09:20:00-07:00'; },
    (r: Record<string, any>) => { r.network[0].t = '2026-10-22 09:20:02'; },
  ]) {
    const r = structuredClone(report()) as Record<string, any>;
    put(r);
    assert.equal(DiagnosticsReport.safeParse(r).success, false);
  }
});

/** A raw POST, so the body can be chunked (no Content-Length) or gzipped. */
async function rawPost(h: Harness, body: Buffer, headers: Record<string, string>) {
  const { request } = await import('node:http');
  const target = new URL(`${h.url}/v2/diagnostics`);
  return new Promise<{ status: number; body: string }>((resolve, reject) => {
    const req = request({ host: target.hostname, port: target.port, path: target.pathname, method: 'POST', headers }, (res) => {
      const chunks: Buffer[] = [];
      res.on('data', (c: Buffer) => chunks.push(c));
      res.on('end', () => resolve({ status: res.statusCode ?? 0, body: Buffer.concat(chunks).toString('utf8') }));
    });
    req.on('error', reject);
    // Written in pieces: Node sends Transfer-Encoding: chunked when no length is set.
    for (let i = 0; i < body.length; i += 64 * 1024) req.write(body.subarray(i, i + 64 * 1024));
    req.end();
  });
}

test('the 2 MB cap holds for chunked and gzipped bodies, not only a declared length', async () => {
  const { h, mem } = await harness();
  try {
    const oversize = Buffer.from(JSON.stringify(report()) + ' '.repeat(2 * 1024 * 1024 + 1), 'utf8');
    const headers = {
      'Content-Type': 'application/json', Authorization: `Bearer ${h.asUser(ALICE)}`, 'Idempotency-Key': String(report().reportId),
    };
    const chunked = await rawPost(h, oversize, headers);
    assert.equal(chunked.status, 400);
    assert.equal((JSON.parse(chunked.body) as { error: { code: string } }).error.code, 'invalid_request');
    const zipped = gzipSync(oversize);
    assert.ok(zipped.length < 100_000, 'small on the wire');
    const gz = await rawPost(h, zipped, { ...headers, 'Content-Encoding': 'gzip' });
    assert.equal(gz.status, 400, 'unpacked past 2 MB');
    const fits = await rawPost(h, Buffer.from(JSON.stringify(report()), 'utf8'), headers);
    assert.equal(fits.status, 200, 'a report under the cap, chunked, is fine');
    assert.equal(mem.rows.size, 1);
  } finally {
    await h.close();
  }
});
