/**
 * BE3.x.lib: GET /v2/podcasts, the podcasts library (contract 03 §2), against
 * a real Postgres (PGlite: root migration 004's podcast_episodes plus the
 * brain's audio_path, and the agent's daily_briefs), with the door suite and
 * the scope's own tests. The brain is never called by this door.
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test, { before } from 'node:test';
import { applyMigration, freshDatabase, type PGlite } from './support/database.js';
import { createAgentBriefTables, createAgentPodcastColumns, createAgentSpendLedger } from './support/agent-tables.js';
import { pgliteQuery } from './support/pglite-query.js';
import { doorSuite } from './support/door-suite.js';
import { startHarness, type Harness } from './support/harness.js';
import { createV2Router } from '../src/doors/router.js';
import { supabaseBriefStore, type BriefDbClient, type BriefRow, type BriefStore, type CreatedBefore } from '../src/briefs/store.js';
import { EPISODE_COLUMNS, supabasePodcastStore, type EpisodeRow, type PodcastStore } from '../src/podcasts/store.js';
import { findLeadBrief, LEAD_SCAN_PAGES, LEAD_WINDOW } from '../src/podcasts/doors.js';
import {
  beforeFor, briefTitle, compare, decodeCursor, encodeCursor, LibraryOut, stampMicros, type Library, type Position,
} from '../src/podcasts/map.js';

const FIXTURES = join(__dirname, '..', '..', 'docs', 'team', 'contracts', 'fixtures', '03');
const fixture = (name: string) => JSON.parse(readFileSync(join(FIXTURES, name), 'utf8')) as { data: unknown };
const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const USER_EPISODE = '00000000-0000-4000-8000-000000000301';
const USER_BRIEF = '00000000-0000-4000-8000-000000000302';
/** Words that must never leave the database through this door. */
const SECRET = 'secret-words-never-listed';

let db: PGlite;
let podcasts: PodcastStore;
let briefs: BriefStore;
let h: Harness;

type Ep = { id?: string; title?: string; status?: string; type?: string; number?: number | null; seconds?: number | null; created: string;
  from?: string | null; to?: string | null; audio?: string | null };
async function insertEpisode(userId: string, e: Ep): Promise<string> {
  const { rows } = await db.query<{ id: string }>(
    `INSERT INTO podcast_episodes (id, user_id, title, description, script, outline, generation_type, status, episode_number, duration_seconds, created_at, covers_period_start, covers_period_end, audio_path)
     VALUES (COALESCE($1::uuid, uuid_generate_v4()), $2, $3, $4, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13) RETURNING id`,
    [e.id ?? null, userId, e.title ?? 'an episode', SECRET, JSON.stringify({ plan: SECRET }), e.type ?? 'weekly', e.status ?? 'ready',
      e.number === undefined ? 1 : e.number, e.seconds === undefined ? 300 : e.seconds, e.created,
      e.from === undefined ? '2027-01-01T00:00:00Z' : e.from, e.to === undefined ? '2027-01-14T00:00:00Z' : e.to,
      e.audio === undefined ? 'u/episode.mp3' : e.audio],
  );
  return rows[0]!.id;
}

type Br = { id?: string; date: string; created: string; kind?: 'brief' | 'quiet'; through?: string; audio?: { seconds: number; first: string } };
async function insertBrief(userId: string, b: Br): Promise<string> {
  const { rows } = await db.query<{ id: string }>(
    `INSERT INTO daily_briefs (id, user_id, brief_date, kind, through_line, spine_movement, items, created_at, audio_status, audio_path, audio_duration_seconds, audio_parts)
     VALUES (COALESCE($1::uuid, uuid_generate_v4()), $2, $3, $4, $5, 'planner v2', '[]', $6, $7, $8, $9, $10) RETURNING id`,
    [b.id ?? null, userId, b.date, b.kind ?? 'brief', b.through ?? `a quieter monday than usual. ${SECRET}`, b.created,
      b.audio ? 'ready' : 'none', b.audio ? 'u/brief.mp3' : null, b.audio?.seconds ?? null,
      JSON.stringify(b.audio ? [{ index: 0, startSeconds: 0, text: b.audio.first }] : [])],
  );
  return rows[0]!.id;
}

const stores = () => ({ podcasts, briefs });

before(async () => {
  db = await freshDatabase();
  await createAgentBriefTables(db);
  await createAgentPodcastColumns(db);
  await createAgentSpendLedger(db);
  // Exercise legacy null access as well as today's NOT NULL schema.
  await db.exec('ALTER TABLE users ALTER COLUMN access DROP NOT NULL');
  podcasts = supabasePodcastStore(pgliteQuery(db));
  briefs = supabaseBriefStore(pgliteQuery(db));
  for (const id of [USER, OTHER]) await db.query(`INSERT INTO users (id, apple_user_id) VALUES ($1, $2)`, [id, `apple-${id}`]);
  await insertEpisode(USER, { id: USER_EPISODE, title: 'the week the plan met the calendar', number: 6, seconds: 612, created: '2027-01-14T16:00:02.114Z' });
  await insertBrief(USER, { id: USER_BRIEF, date: '2027-01-15', created: '2027-01-15T07:58:00.000Z', audio: { seconds: 248, first: 'a quieter monday than usual.' } });
  await insertEpisode(OTHER, { title: 'not yours', created: '2027-01-15T09:00:00.000Z' });
  await insertBrief(OTHER, { date: '2027-01-15', created: '2027-01-15T09:00:00.000Z' });
  h = await startHarness({ podcasts, briefs });
});
test.after(() => h.close());

/** What the suite's person's library is: the brief (15 Jan, voiced) is newer than the episode, so it leads; `hero` stays the newest episode. */
const userLibrary = (): Library => {
  const episode = {
    id: USER_EPISODE, kind: 'weekly' as const, number: 6, title: 'the week the plan met the calendar', durationSeconds: 612, timing: 'estimated' as const,
    createdAt: '2027-01-14T16:00:02.114Z', coversFrom: '2027-01-01', coversTo: '2027-01-14', hasAudio: true,
  };
  return {
    hero: episode,
    lead: { kind: 'brief', brief: { id: USER_BRIEF, date: '2027-01-15', title: 'a quieter monday than usual', durationSeconds: 248, hasAudio: true } },
    upcoming: { state: 'none' },
    items: [{ kind: 'episode', episode }],
    nextCursor: null,
  };
};

doorSuite({
  method: 'GET', path: '/v2/podcasts', bucket: 'read',
  invalid: { query: 'limit=0' },
  // Through the real /v2 router, with the stores on this database.
  v2Router: (door, deps) => createV2Router(door, { ...deps, podcasts: stores() }),
  expect: () => userLibrary(),
});

// ── The scope's tests ────────────────────────────────────────────────────────

const code = (body: unknown) => (body as { error?: { code?: string } }).error?.code;
const data = (body: unknown) => LibraryOut.parse((body as { data: unknown }).data);
let uid = 0;
async function person(access: string | null = 'member'): Promise<{ id: string; auth: Record<string, string> }> {
  const id = `44444444-4444-4444-8444-${String(++uid).padStart(12, '0')}`;
  await db.query(`INSERT INTO users (id, apple_user_id) VALUES ($1, $2)`, [id, `apple-${id}`]);
  await db.query('UPDATE users SET access = $2 WHERE id = $1', [id, access]);
  return { id, auth: { Authorization: `Bearer ${h.asUser(id)}` } };
}
const library = async (auth: Record<string, string>, query = '') => {
  const res = await h.request('GET', `/v2/podcasts${query ? `?${query}` : ''}`, undefined, auth);
  assert.equal(res.status, 200, JSON.stringify(res.body));
  return data(res.body);
};
const idOf = (item: Library['items'][number]) => (item.kind === 'episode' ? item.episode.id : item.kind === 'brief' ? item.brief.id : 'unknown');

async function mark(userId: string, model: string, ageDays = 0, kind = 'first_episode_try'): Promise<void> {
  await db.query(`INSERT INTO spend_ledger (user_id, at, kind, usd, model)
    VALUES ($1, $2, $3, 0, $4)`, [userId, new Date(h.clock.now - ageDays * 86_400_000).toISOString(), kind, model]);
}

async function material(userId: string, type = 'text', d = db): Promise<void> {
  await d.query(`INSERT INTO raw_content (user_id, content_type, content, created_at, content_date) VALUES ($1, $2, $3, $4, $5)`,
    [userId, type, SECRET, new Date(h.clock.now - 30 * 86_400_000).toISOString(), '2020-01-01T00:00:00Z']);
}

test('first episode: member, staff and null access without ready episodes are making', async () => {
  for (const access of ['member', 'staff', null]) {
    const p = await person(access);
    await material(p.id);
    await insertEpisode(p.id, { status: 'generating', created: '2027-01-01T00:00:00Z' });
    assert.deepEqual((await library(p.auth)).upcoming, { state: 'making' });
  }
});

test('first episode: both quiet models produce a lowercase line without nextAt', async () => {
  for (const model of ['quiet_week', 'nothing_safe_to_say']) {
    const p = await person();
    await mark(p.id, model);
    const lib = await library(p.auth);
    assert.ok(lib.upcoming?.state === 'quietWeek');
    assert.ok(lib.upcoming.line.trim().length > 0);
    assert.equal(lib.upcoming.line, lib.upcoming.line.toLowerCase());
    assert.deepEqual(Object.keys(lib.upcoming).sort(), ['line', 'state']);
  }
});

test('first episode: quiet shows for seven days, then none; a newer arrival goes back to making', async () => {
  const arrival = async (userId: string, ageDays: number) => db.query(
    `INSERT INTO raw_content (user_id, content_type, content, created_at, content_date)
     VALUES ($1, 'text', $2, $3, $4)`,
    [userId, SECRET, new Date(h.clock.now - ageDays * 86_400_000).toISOString(), '2020-01-01T00:00:00Z'],
  );
  const state = async (auth: Record<string, string>) => (await library(auth)).upcoming?.state;
  // Boundaries: under seven days, exactly seven days (still quiet), just over (none, never making).
  for (const [ageDays, want] of [[6.9, 'quietWeek'], [7, 'quietWeek'], [7.01, 'none'], [30, 'none']] as const) {
    const p = await person();
    await material(p.id);
    await mark(p.id, 'quiet_week', ageDays);
    assert.equal(await state(p.auth), want, `mark ${ageDays} days old`);
  }
  const p = await person();
  await mark(p.id, 'quiet_week', 3);
  const other = await person();
  await arrival(other.id, 0);
  await arrival(p.id, 4);
  assert.equal(await state(p.auth), 'quietWeek', 'earlier and other-person arrivals do not clear quiet');
  await arrival(p.id, 3);
  assert.equal(await state(p.auth), 'quietWeek', 'an arrival at the mark stays quiet');
  await arrival(p.id, 2);
  assert.deepEqual((await library(p.auth)).upcoming, { state: 'making' });
  // An old mark followed by an arrival falls through to making; old with nothing newer is none.
  const old = await person();
  await mark(old.id, 'quiet_week', 10);
  await arrival(old.id, 1);
  assert.deepEqual((await library(old.auth)).upcoming, { state: 'making' });
  await mark(p.id, 'nothing_safe_to_say', 1);
  assert.equal(await state(p.auth), 'quietWeek');
  await insertEpisode(p.id, { created: '2027-01-01T00:00:00Z' });
  assert.deepEqual((await library(p.auth)).upcoming, { state: 'none' });
});

test('first episode: no material (only onboarding answers, all skipped) is none, not making', async () => {
  const p = await person();
  assert.deepEqual((await library(p.auth)).upcoming, { state: 'none' });
  await material(p.id, 'onboarding_answer');
  assert.deepEqual((await library(p.auth)).upcoming, { state: 'none' });
  await material(p.id, 'onboarding_profile');
  assert.deepEqual((await library(p.auth)).upcoming, { state: 'making' });
});

test('first episode: waitlisted, approved and suspended access have no upcoming episode', async () => {
  for (const access of ['waitlisted', 'approved', 'suspended']) {
    const p = await person(access);
    assert.deepEqual((await library(p.auth)).upcoming, { state: 'none' });
    await mark(p.id, 'quiet_week');
    assert.deepEqual((await library(p.auth)).upcoming, { state: 'none' });
  }
});

test('first episode: reaching the daily retry cap stays making', async () => {
  const p = await person(), other = await person();
  await material(p.id);
  for (let i = 0; i < 3; i++) await mark(other.id, 'failed');
  await mark(other.id, 'quiet_week');
  await mark(p.id, 'failed', 2);
  await mark(p.id, 'quiet_week', 0, 'another_kind');
  assert.deepEqual((await library(p.auth)).upcoming, { state: 'making' });
  await mark(p.id, 'failed');
  await mark(p.id, 'failed');
  assert.deepEqual((await library(p.auth)).upcoming, { state: 'making' });
  await mark(p.id, 'failed');
  assert.deepEqual((await library(p.auth)).upcoming, { state: 'making' });
});

test('first episode: legacy 42703 access lookup falls back to an existing member', async () => {
  const legacyDb = await freshDatabase();
  try {
    await createAgentSpendLedger(legacyDb);
    await legacyDb.query('INSERT INTO users (id, apple_user_id) VALUES ($1, $2)', [USER, 'legacy-test']);
    await material(USER, 'text', legacyDb);
    await legacyDb.exec('ALTER TABLE users DROP COLUMN access');
    const client = pgliteQuery(legacyDb);
    const missing = await client.from('users').select('access').eq('id', USER).maybeSingle();
    assert.equal(missing.error?.code, '42703');
    assert.deepEqual(await supabasePodcastStore(client).firstEpisode?.(USER, h.clock.now), { state: 'making' });
  } finally {
    await legacyDb.close();
  }
});

test('first episode: rejecting stores and ledger failures preserve the page and count the fallback', async () => {
  const p = await person();
  const brief = await insertBrief(p.id, { date: '2027-01-01', created: '2027-01-01T08:00:00Z' });
  const client = pgliteQuery(db);
  const brokenLedger = supabasePodcastStore({ from: (table) => client.from(table === 'spend_ledger' ? 'missing_spend_ledger' : table) });
  for (const store of [
    { ...podcasts, firstEpisode: async () => { throw new Error(SECRET); } },
    brokenLedger,
  ]) {
    const local = await startHarness({ podcasts: store, briefs });
    try {
      const res = await local.request('GET', '/v2/podcasts', undefined, { Authorization: `Bearer ${local.asUser(p.id)}` });
      assert.equal(res.status, 200);
      const lib = data(res.body);
      assert.deepEqual(lib.upcoming, { state: 'none' });
      assert.deepEqual(lib.items.map(idOf), [brief]);
      const logs = local.logLines.map((line) => JSON.parse(line) as Record<string, unknown>).filter((line) => line.door === 'podcasts.library');
      assert.equal(logs.length, 1);
      assert.equal(logs[0]!.failures, 1);
      assert.ok(!local.logLines.join('\n').includes(SECRET));
    } finally {
      await local.close();
    }
  }
});

test('first episode: page two omits upcoming even without a hero', async () => {
  const p = await person();
  await material(p.id);
  for (const day of ['01', '02']) await insertBrief(p.id, { date: `2027-01-${day}`, created: `2027-01-${day}T08:00:00Z` });
  const first = await library(p.auth, 'limit=1');
  assert.deepEqual(first.upcoming, { state: 'making' });
  assert.ok(first.nextCursor);
  const next = await library(p.auth, `limit=1&cursor=${encodeURIComponent(first.nextCursor)}`);
  assert.equal('upcoming' in next, false);
});

test('making and quiet fixtures share the LibraryOut shape', () => {
  for (const name of ['podcasts.library.making.json', 'podcasts.library.quiet.json']) LibraryOut.parse(fixture(name).data);
});

/** Every page from the first, by following nextCursor. */
async function walk(auth: Record<string, string>, limit: number): Promise<{ hero: string | null; ids: string[]; pages: Library[] }> {
  const pages: Library[] = [];
  let cursor: string | null = null;
  do {
    const page: Library = await library(auth, `limit=${limit}${cursor ? `&cursor=${encodeURIComponent(cursor)}` : ''}`);
    pages.push(page);
    cursor = page.nextCursor;
    assert.ok(pages.length < 50, 'paging ends');
  } while (cursor);
  return { hero: pages[0]!.hero?.id ?? null, ids: pages.flatMap((p) => p.items.map(idOf)), pages };
}

test('the newest ready episode is the hero and is never in items; the rest merge newest first', async () => {
  const p = await person();
  const hero = await insertEpisode(p.id, { created: '2027-01-10T16:00:00.000Z', title: 'newest' });
  const older = await insertEpisode(p.id, { created: '2027-01-03T16:00:00.000Z', title: 'older' });
  const b1 = await insertBrief(p.id, { date: '2027-01-12', created: '2027-01-12T08:00:00.000Z' });
  const b0 = await insertBrief(p.id, { date: '2027-01-05', created: '2027-01-05T08:00:00.000Z' });
  const lib = await library(p.auth);
  assert.equal(lib.hero?.id, hero);
  assert.deepEqual(lib.items.map(idOf), [b1, b0, older]);
  assert.deepEqual(lib.upcoming, { state: 'none' });
  for (const limit of [1, 2, 3]) {
    const all = await walk(p.auth, limit);
    assert.deepEqual(all.ids, [b1, b0, older], `limit ${limit}`);
    assert.ok(!all.ids.includes(hero), 'the hero is never repeated');
    for (const later of all.pages.slice(1)) {
      assert.equal(later.hero, null, 'the hero comes on the first page only');
      assert.equal('upcoming' in later, false, 'upcoming comes on the first page only');
    }
  }
});

// Founder, 5 Nov (F65): the newest ready item leads, brief or episode.
test('the newest item leads when it is a voiced brief: lead is the brief, hero stays the newest episode, and the brief is not under earlier', async () => {
  const p = await person();
  const episode = await insertEpisode(p.id, { created: '2027-01-10T16:00:00.000Z', title: 'newest episode' });
  const older = await insertEpisode(p.id, { created: '2027-01-03T16:00:00.000Z' });
  const brief = await insertBrief(p.id, { date: '2027-01-12', created: '2027-01-12T08:00:00.000Z', audio: { seconds: 200, first: 'today in a line.' } });
  const olderBrief = await insertBrief(p.id, { date: '2027-01-05', created: '2027-01-05T08:00:00.000Z' });
  const lib = await library(p.auth);
  assert.equal(lib.lead?.kind, 'brief');
  assert.equal(lib.lead?.kind === 'brief' && lib.lead.brief.id, brief);
  assert.equal(lib.hero?.id, episode, 'hero is still the newest episode: onboarding and upcoming key off it, and older builds draw it');
  assert.deepEqual(lib.items.map(idOf), [episode, olderBrief, older], 'the lead is not repeated; the newest episode is still listed');
  for (const limit of [1, 2, 3]) {
    const all = await walk(p.auth, limit);
    assert.deepEqual(all.ids, [episode, olderBrief, older], `limit ${limit}`);
    assert.ok(!all.ids.includes(brief), 'the lead is never under earlier');
    for (const later of all.pages.slice(1)) assert.equal('lead' in later, false, 'the lead comes on the first page only');
  }
});

test('the newest item leads when it is an episode: lead is that episode, the same as hero, and it is not under earlier', async () => {
  const p = await person();
  const episode = await insertEpisode(p.id, { created: '2027-01-12T16:00:00.000Z' });
  const brief = await insertBrief(p.id, { date: '2027-01-10', created: '2027-01-10T08:00:00.000Z', audio: { seconds: 200, first: 'a line.' } });
  const lib = await library(p.auth);
  assert.equal(lib.lead?.kind === 'episode' && lib.lead.episode.id, episode);
  assert.equal(lib.hero?.id, episode);
  assert.deepEqual(lib.items.map(idOf), [brief]);
  const all = await walk(p.auth, 1);
  assert.ok(!all.ids.includes(episode));
});

test('a newer brief with no audio yet does not lead; it waits under earlier. A brief alone leads, and hero stays null', async () => {
  const p = await person();
  const episode = await insertEpisode(p.id, { created: '2027-01-10T16:00:00.000Z' });
  const silent = await insertBrief(p.id, { date: '2027-01-12', created: '2027-01-12T08:00:00.000Z' });
  let lib = await library(p.auth);
  assert.equal(lib.lead?.kind === 'episode' && lib.lead.episode.id, episode);
  assert.deepEqual(lib.items.map(idOf), [silent]);

  const q = await person();
  const only = await insertBrief(q.id, { date: '2027-01-12', created: '2027-01-12T08:00:00.000Z', audio: { seconds: 90, first: 'one line.' } });
  lib = await library(q.auth);
  assert.equal(lib.hero, null, 'no episode: hero is null, so `upcoming` is still computed for it');
  assert.equal(lib.lead?.kind === 'brief' && lib.lead.brief.id, only);
  assert.deepEqual(lib.items, []);
  assert.ok(lib.upcoming, 'upcoming still comes, keyed to episodes only');
});

// Review on #388: more silent briefs than one look (LEAD_WINDOW) above the voiced one must not hide it.
test('a voiced brief under more than LEAD_WINDOW silent ones still leads, over an older episode, and is not under earlier', async () => {
  const p = await person();
  const episode = await insertEpisode(p.id, { created: '2026-01-01T16:00:00.000Z' });
  const voiced = await insertBrief(p.id, { date: '2026-02-01', created: '2026-02-01T08:00:00.000Z', audio: { seconds: 120, first: 'still here.' } });
  for (let i = 0; i < LEAD_WINDOW + 5; i++) {
    const day = new Date(Date.UTC(2026, 1, 2 + i)).toISOString().slice(0, 10);
    await insertBrief(p.id, { date: day, created: `${day}T08:00:00.000Z` });
  }
  const lib = await library(p.auth);
  assert.equal(lib.lead?.kind === 'brief' && lib.lead.brief.id, voiced);
  assert.equal(lib.hero?.id, episode);
  const all = await walk(p.auth, 10);
  assert.ok(!all.ids.includes(voiced), 'the lead is never under earlier, on any page');
  assert.ok(all.ids.includes(episode));
});

test('the lead search stops past the hero, at the end of the briefs, or after LEAD_SCAN_PAGES looks (exhausted)', async () => {
  const silent = (n: number, start: number) => Array.from({ length: n }, (_, i) => {
    const at = new Date(Date.UTC(2026, 0, 1) + (start - i) * 3_600_000).toISOString();
    return { id: `b${start - i}`, createdKey: at, audioStatus: 'none' } as unknown as BriefRow & { createdKey: string };
  });
  const looks: Array<CreatedBefore | null> = [];
  const store = (total: number) => ({
    listBeforeCreated: async (_u: string, before: CreatedBefore | null, limit: number) => {
      looks.push(before);
      const all = silent(total, 100_000);
      const from = before ? all.findIndex((r) => r.createdKey < before.at || (r.createdKey === before.at && before.tie !== 'none' && (before.tie === 'all' || r.id < before.tie.below))) : 0;
      return from < 0 ? [] : all.slice(from, from + limit);
    },
  });
  // no voiced brief, no hero, endless briefs: gives up after LEAD_SCAN_PAGES looks
  let r = await findLeadBrief(store(10_000), 'u', null);
  assert.deepEqual([r.brief, r.exhausted, looks.length], [null, true, LEAD_SCAN_PAGES]);
  // a short list ends the search, not exhausted
  looks.length = 0;
  r = await findLeadBrief(store(LEAD_WINDOW + 3), 'u', null);
  assert.deepEqual([r.brief, r.exhausted, looks.length], [null, false, 2]);
  // the hero is newer than the first look's last brief: older briefs can't lead, so one look is enough
  looks.length = 0;
  const hero = { id: 'e', createdKey: new Date(Date.UTC(2026, 0, 1) + 100_000 * 3_600_000).toISOString() } as unknown as EpisodeRow;
  r = await findLeadBrief(store(10_000), 'u', hero);
  assert.deepEqual([r.brief, r.exhausted, looks.length], [null, false, 1]);
});

test('items sharing one timestamp page without repeats or gaps, episodes before briefs, then by id', async () => {
  const p = await person();
  const at = '2027-01-08T12:00:00.000Z';
  const hero = await insertEpisode(p.id, { created: '2027-01-09T12:00:00.000Z' });
  const e = [
    await insertEpisode(p.id, { id: '00000000-0000-4000-8000-0000000003a1', created: at }),
    await insertEpisode(p.id, { id: '00000000-0000-4000-8000-0000000003a2', created: at }),
  ];
  const b = [
    await insertBrief(p.id, { id: '00000000-0000-4000-8000-0000000003b1', date: '2027-01-06', created: at }),
    await insertBrief(p.id, { id: '00000000-0000-4000-8000-0000000003b2', date: '2027-01-07', created: at }),
  ];
  const last = await insertEpisode(p.id, { created: '2027-01-01T12:00:00.000Z' });
  const expected = [e[1]!, e[0]!, b[1]!, b[0]!, last];
  for (const limit of [1, 2, 3, 4, 50]) {
    const all = await walk(p.auth, limit);
    assert.equal(all.hero, hero);
    assert.deepEqual(all.ids, expected, `limit ${limit}: every item once, in order`);
  }
});

test('quiet briefs, generating and failed episodes never appear', async () => {
  const p = await person();
  const ready = await insertEpisode(p.id, { created: '2027-01-02T16:00:00.000Z' });
  await insertEpisode(p.id, { created: '2027-01-09T16:00:00.000Z', status: 'generating' });
  await insertEpisode(p.id, { created: '2027-01-08T16:00:00.000Z', status: 'failed' });
  await insertBrief(p.id, { date: '2027-01-07', created: '2027-01-07T08:00:00.000Z', kind: 'quiet', through: "nothing new since your last brief. i'll keep listening." });
  const brief = await insertBrief(p.id, { date: '2027-01-06', created: '2027-01-06T08:00:00.000Z' });
  const lib = await library(p.auth);
  assert.equal(lib.hero?.id, ready, 'the newest READY episode, not a newer one being made');
  assert.deepEqual(lib.items.map(idOf), [brief]);
});

test('a tampered or undecodable cursor is invalid_request', async () => {
  const p = await person();
  const good: Position = { at: '2027-01-08T12:00:00.000Z', kind: 'episode', id: USER_EPISODE };
  const raw = (s: string) => Buffer.from(s, 'utf8').toString('base64url');
  for (const cursor of [
    'not a cursor!', raw('2027-01-08T12:00:00.000Z|goal|00000000-0000-4000-8000-000000000301'),
    raw('yesterday|episode|00000000-0000-4000-8000-000000000301'), raw('2027-01-08T12:00:00.000Z|episode|1 OR 1=1'),
    raw('2027-01-08T12:00:00.000Z|episode'), raw(JSON.stringify({ d: '2027-01-08' })), `${encodeCursor(good)}!`,
  ]) {
    const res = await h.request('GET', `/v2/podcasts?cursor=${encodeURIComponent(cursor)}`, undefined, p.auth);
    assert.equal(res.status, 400, cursor);
    assert.equal(code(res.body), 'invalid_request');
  }
  assert.equal((await h.request('GET', '/v2/podcasts?limit=51', undefined, p.auth)).status, 400, 'limit is 1-50');
  assert.deepEqual(decodeCursor(encodeCursor(good)), good);
});

test("another person's episodes and briefs never appear, on any page", async () => {
  const a = await person(), b = await person();
  const mine = await insertEpisode(a.id, { created: '2027-01-02T16:00:00.000Z' });
  const myBrief = await insertBrief(a.id, { date: '2027-01-01', created: '2027-01-01T08:00:00.000Z' });
  // b's rows are newer and older than a's, so a missing owner filter would show on either side.
  const theirs = [
    await insertEpisode(b.id, { created: '2027-01-12T16:00:00.000Z' }),
    await insertEpisode(b.id, { created: '2026-12-01T16:00:00.000Z' }),
    await insertBrief(b.id, { date: '2027-01-11', created: '2027-01-11T08:00:00.000Z' }),
    await insertBrief(b.id, { date: '2026-12-02', created: '2026-12-02T08:00:00.000Z' }),
  ];
  for (const limit of [1, 20]) {
    const all = await walk(a.auth, limit);
    assert.equal(all.hero, mine);
    assert.deepEqual(all.ids, [myBrief]);
    const text = JSON.stringify(all.pages);
    for (const id of theirs) assert.ok(!text.includes(id), 'never another person\'s row');
  }
  // A cursor made from b's own position lists only a's rows from there.
  const fromTheirs = encodeCursor({ at: '2027-01-12T16:00:00.000Z', kind: 'episode', id: theirs[0]! });
  const page = await library(a.auth, `cursor=${encodeURIComponent(fromTheirs)}`);
  assert.deepEqual(page.items.map(idOf), [myBrief]);
  assert.equal(page.hero, null);
});

test('the store asks for named columns only: never the embedding, script, outline or description', async () => {
  const selected: string[] = [];
  const recording = pgliteQuery(db);
  const spy: BriefDbClient = { from: (t) => { const f = recording.from(t); return { ...f, select: (c) => { selected.push(c); return f.select(c); } }; } };
  await supabasePodcastStore(spy).library(USER, { at: '2027-02-01T00:00:00.000Z', tie: 'all' }, 5);
  assert.ok(selected.length >= 2, 'both the older and the tied query were checked');
  for (const cols of [...selected, EPISODE_COLUMNS]) {
    const names = cols.split(',').map((c) => c.trim());
    assert.ok(!names.includes('*'));
    for (const banned of ['summary_embedding', 'script', 'outline', 'description']) assert.ok(!names.includes(banned), banned);
  }
  const res = await h.request('GET', '/v2/podcasts', undefined, { Authorization: `Bearer ${h.asUser(USER)}` });
  assert.ok(!JSON.stringify(res.body).includes(SECRET), 'no script, outline, description or brief words in the answer');
});

test('a member with material and no episode is making its first episode', async () => {
  const p = await person();
  await material(p.id);
  const res = await h.request('GET', '/v2/podcasts', undefined, p.auth);
  assert.deepEqual(data(res.body), { hero: null, upcoming: { state: 'making' }, items: [], nextCursor: null });
});

test('an unknown generation type is kind unknown and counted in the log; the log has no words', async () => {
  const p = await person();
  await insertEpisode(p.id, { created: '2027-01-09T16:00:00.000Z', type: 'milestone', number: null, seconds: null, from: null, to: null, audio: null, title: `a milestone ${SECRET}` });
  await insertEpisode(p.id, { created: '2027-01-02T16:00:00.000Z', type: 'on_demand' });
  const before = h.logLines.length;
  const lib = await library(p.auth);
  assert.equal(lib.hero?.kind, 'unknown');
  assert.deepEqual(
    { ...lib.hero, title: undefined, id: undefined, createdAt: undefined },
    { kind: 'unknown', durationSeconds: 0, timing: 'unknown', hasAudio: false, title: undefined, id: undefined, createdAt: undefined },
    'no number, no covers dates, no audio when the row has none',
  );
  assert.equal(lib.items[0]?.kind === 'episode' && lib.items[0].episode.kind, 'onDemand');
  const lines = h.logLines.slice(before).map((l) => JSON.parse(l) as Record<string, unknown>).filter((l) => l.door === 'podcasts.library');
  assert.equal(lines.length, 1);
  assert.equal(lines[0]!.userId, p.id);
  assert.equal(lines[0]!.status, 200);
  assert.equal(lines[0]!.events, 2, 'items listed, hero included');
  assert.equal(lines[0]!.nulledFields, 1, 'one unknown kind');
  assert.ok(!h.logLines.join('\n').includes(SECRET) && !h.logLines.join('\n').includes('milestone'), 'never a title in the log');
});

test('a first episode is stored and comes out as kind "first"', async () => {
  // BE.first-kind: migration 029 lets the row in (the CHECK allowed only weekly / on_demand / milestone),
  // and the map names it `first` (contract 03 §1), as hero and as an item. Nothing is counted unknown.
  const p = await person();
  const first = await insertEpisode(p.id, { created: '2027-01-02T16:00:00.000Z', type: 'first', number: 1, title: 'your first episode' });
  const weekly = await insertEpisode(p.id, { created: '2027-01-09T16:00:00.000Z', type: 'weekly', number: 2 });
  const before = h.logLines.length;
  const lib = await library(p.auth);
  assert.equal(lib.hero?.id, weekly);
  assert.equal(lib.hero?.kind, 'weekly');
  assert.equal(lib.items.length, 1);
  assert.ok(lib.items[0]?.kind === 'episode', 'the first episode is listed as an episode');
  assert.equal(lib.items[0].episode.id, first);
  assert.equal(lib.items[0].episode.kind, 'first');
  assert.equal(lib.items[0].episode.number, 1);
  // Newest first: when the first episode is the newest ready one, it is the hero with the same kind.
  const q = await person();
  const only = await insertEpisode(q.id, { created: '2027-01-02T16:00:00.000Z', type: 'first', number: 1 });
  const solo = await library(q.auth);
  assert.equal(solo.hero?.id, only);
  assert.equal(solo.hero?.kind, 'first');
  const lines = h.logLines.slice(before).map((l) => JSON.parse(l) as Record<string, unknown>).filter((l) => l.door === 'podcasts.library');
  assert.equal(lines.length, 2);
  for (const line of lines) assert.equal(line.nulledFields ?? 0, 0, 'first is a contract kind, never unknown');
  // Migration 029 is idempotent: applied again on a database that has it, the rows stay and `first` still goes in.
  await applyMigration(db, '029_episode_kind_first.sql');
  await insertEpisode(q.id, { created: '2027-01-03T16:00:00.000Z', type: 'first', number: 2 });
  assert.equal((await library(q.auth)).items.length, 1);
  await assert.rejects(insertEpisode(q.id, { created: '2027-01-04T16:00:00.000Z', type: 'other' }), /generation_type_check/, 'the CHECK is still there');
});

test('listBeforeCreated returns the rows list returns for a plain account, and list is unchanged', async () => {
  const p = await person();
  const ids = [];
  for (let d = 1; d <= 5; d++) ids.push(await insertBrief(p.id, { date: `2027-01-0${d}`, created: `2027-01-0${d}T08:00:00.000Z` }));
  const listed = (await briefs.list(p.id, null, 10)).map((r) => r.id);
  const byCreated = (await briefs.listBeforeCreated(p.id, null, 10)).map((r) => r.id);
  assert.deepEqual(byCreated, listed);
  assert.deepEqual(listed, [...ids].reverse());
  const after = await briefs.listBeforeCreated(p.id, { at: '2027-01-03T08:00:00.000Z', tie: 'none' }, 10);
  assert.deepEqual(after.map((r) => r.id), [ids[1], ids[0]]);
  // A quiet brief: list still shows it (the brief doors are unchanged); the library's method leaves it out.
  const quiet = await insertBrief(p.id, { date: '2027-01-06', created: '2027-01-06T08:00:00.000Z', kind: 'quiet', through: 'quiet.' });
  assert.equal((await briefs.list(p.id, null, 10))[0]!.id, quiet);
  assert.ok(!(await briefs.listBeforeCreated(p.id, null, 10)).some((r) => r.id === quiet));
});

test('a brief is titled by its first sentence, cut at 80, and has a duration only with audio', async () => {
  assert.equal(briefTitle('a quieter monday than usual. the walk came up again.'), 'a quieter monday than usual');
  assert.equal(briefTitle('did you sleep? more later.'), 'did you sleep?');
  assert.equal(briefTitle('no full stop at all'), 'no full stop at all');
  assert.equal(briefTitle('x'.repeat(120)).length, 80);
  const p = await person();
  // An emoji straddling UTF-16 unit 80 is kept whole: a cut through the pair would leave a
  // lone surrogate, which iOS's JSONDecoder refuses, failing the whole page.
  const straddling = briefTitle(`${'x'.repeat(79)}😀 and more after it.`);
  assert.equal(straddling, `${'x'.repeat(79)}😀`);
  assert.ok(!/\\ud[89ab][0-9a-f]{2}(?!\\ud[c-f])/i.test(JSON.stringify(straddling)), 'no lone surrogate in the JSON');
  const q = await person();
  await insertBrief(q.id, { date: '2027-01-04', created: '2027-01-04T08:00:00.000Z', audio: { seconds: 60, first: `${'y'.repeat(79)}🎧 then the rest.` } });
  const emoji = await library(q.auth);
  // the one voiced brief leads (Founder, 5 Nov)
  assert.equal(emoji.lead?.kind === 'brief' && emoji.lead.brief.title, `${'y'.repeat(79)}🎧`);
  await insertBrief(p.id, { date: '2027-01-03', created: '2027-01-03T08:00:00.000Z', through: 'two things from the weekend. one more.' });
  const lib = await library(p.auth);
  assert.deepEqual(lib.items, [{ kind: 'brief', brief: { id: (lib.items[0] as { brief: { id: string } }).brief.id, date: '2027-01-03', title: 'two things from the weekend', hasAudio: false } }]);
});

test('order and cursors are exact to the microsecond (the database keeps them; supabase-js returns them)', () => {
  assert.equal(stampMicros('2027-01-08T12:00:00.000100+00:00'), Date.parse('2027-01-08T12:00:00Z') * 1000 + 100);
  assert.equal(stampMicros('2027-01-08T12:00:00Z'), Date.parse('2027-01-08T12:00:00Z') * 1000);
  assert.equal(stampMicros('2027-01-08 12:00:00.5+01'), Date.parse('2027-01-08T11:00:00Z') * 1000 + 500_000);
  assert.equal(stampMicros('tomorrow'), null);
  const a: Position = { at: '2027-01-08T12:00:00.000900+00:00', kind: 'brief', id: '00000000-0000-4000-8000-000000000001' };
  const b: Position = { at: '2027-01-08T12:00:00.000100+00:00', kind: 'episode', id: '00000000-0000-4000-8000-000000000002' };
  assert.ok(compare(a, b) < 0, 'a microsecond later comes first, whatever the kind');
  assert.deepEqual(beforeFor('episode', a), { at: a.at, tie: 'none' });
  assert.deepEqual(beforeFor('brief', a), { at: a.at, tie: { below: a.id } });
  assert.deepEqual(beforeFor('brief', b), { at: b.at, tie: 'all' });
  assert.equal(decodeCursor(encodeCursor(a))?.at, a.at, 'the cursor keeps the microseconds');
});
