/**
 * The backend half of performance audit part 1, batch P3: fewer round trips,
 * with the same answers.
 *   B3  the conversation store stops asking for marker columns the database lacks
 *   B6  the user lookup remembers which columns the database has (never the row)
 *   B7  firstEpisode reads together what does not depend on each other
 *   B8  the sources list asks once which connections hold data, and still
 *       works where that one question cannot be answered
 */
import assert from 'node:assert/strict';
import test from 'node:test';
import { NO_MARKERS_TTL_MS, supabaseConversationStore, type ConversationDbClient } from '../src/conversation/store.js';
import { COLUMN_SET_TTL_MS, userLookupWith, type UserRowsClient } from '../src/middleware/auth.js';
import { supabasePodcastStore, type PodcastDbClient } from '../src/podcasts/store.js';
import { NO_FUNCTION_TTL_MS, supabaseSourceStore, type SourceDbClient, type SourceFilter } from '../src/sources/store.js';
import { freshDatabase, insertUser } from './support/database.js';
import { createAgentSpendLedger } from './support/agent-tables.js';
import { pgliteQuery } from './support/pglite-query.js';

const USER = '11111111-1111-4111-8111-111111111111';

// ── B3 ──────────────────────────────────────────────────────────────────────

/** conversation_turns with or without the brain's marker columns; counts what was selected. */
function fakeTurns(state: { markers: boolean }) {
  const selects: string[] = [];
  const turns = [
    { role: 'person', text: 'hello', used: [], created_at: '2026-11-16T10:00:00.000Z', client_turn_id: null, reply_state: null },
    { role: 'companion', text: 'hi', used: [], created_at: '2026-11-16T10:00:00.001Z', client_turn_id: null, reply_state: null },
  ];
  const db: ConversationDbClient = {
    rpc: async () => ({ data: null, error: null }),
    from: () => ({
      select(columns: string) {
        selects.push(columns);
        const marked = /client_turn_id|reply_state|reply_turn_id/.test(columns);
        const answer = !state.markers && marked ? { data: null, error: { code: '42703' } }
          : { data: columns.startsWith('reply_state') ? [] : turns, error: null };
        const q = { eq: () => q, gte: () => q, order: () => q, limit: () => q, then: (ok: (r: typeof answer) => unknown) => Promise.resolve(answer).then(ok) };
        return q as never;
      },
    }),
  };
  return { db, selects };
}
const ask = { userId: USER, clientTurnId: '22222222-2222-4222-8222-222222222222', text: 'hello', sinceIso: '2026-11-16T09:59:58.000Z' };
const found = { landed: true, state: 'complete', companion: { text: 'hi', used: [] } };

test('B3: a database without marker columns is asked for them once, not on every poll; asked again after a while', async () => {
  const state = { markers: false };
  const { db, selects } = fakeTurns(state);
  let now = 1_000_000;
  const store = supabaseConversationStore(db, { now: () => now });
  assert.deepEqual(await store.findLanded(ask), found);
  assert.deepEqual(selects, ['reply_state,reply_turn_id,raw_content_id', 'role,text,used,created_at'], 'first poll: one failed look, then the 150 lookup');
  selects.length = 0;
  for (let i = 0; i < 5; i++) assert.deepEqual(await store.findLanded(ask), found);
  assert.deepEqual(selects, Array(5).fill('role,text,used,created_at'), 'later polls: one read each');

  // The brain's migration lands while this server keeps running: found within the window, no restart.
  state.markers = true;
  selects.length = 0;
  now += NO_MARKERS_TTL_MS - 1;
  await store.findLanded(ask);
  assert.deepEqual(selects, ['role,text,used,created_at'], 'still inside the window');
  selects.length = 0;
  now += 1;
  assert.deepEqual(await store.findLanded(ask), found);
  assert.deepEqual(selects, ['reply_state,reply_turn_id,raw_content_id', 'role,text,used,created_at,client_turn_id,reply_state'], 'asked again, and now read the marked way');
  selects.length = 0;
  await store.findLanded(ask);
  assert.equal(selects[0], 'reply_state,reply_turn_id,raw_content_id', 'with the columns there, the marker is read every time (it is the exact answer)');
});

// ── B6 ──────────────────────────────────────────────────────────────────────

function fakeUsers(state: { has: (columns: string) => boolean; row: Record<string, unknown> | null; fail?: string }) {
  const reads: string[] = [];
  const client: UserRowsClient = { from: () => ({ select: (columns: string) => ({ eq: () => ({ maybeSingle: async () => {
    reads.push(columns);
    if (state.fail) return { data: null, error: { code: state.fail } };
    if (!state.has(columns)) return { data: null, error: { code: '42703' } };
    // Only the columns asked for come back, as from the database.
    const asked = columns.split(',').map((c) => c.trim());
    return { data: state.row && Object.fromEntries(Object.entries(state.row).filter(([k]) => asked.includes(k))), error: null };
  } }) }) }) };
  return { client, reads };
}

test('B6: the lookup remembers which columns exist, never the row; a new column is found without a restart', async () => {
  const state: { has: (c: string) => boolean; row: Record<string, unknown> | null; fail?: string } = {
    has: (c) => !c.includes('access'), row: { id: USER, apple_user_id: 'a', email: null, token_version: 3 },
  };
  const { client, reads } = fakeUsers(state);
  let now = 5_000_000;
  const lookup = userLookupWith(client, { now: () => now });
  assert.equal((await lookup(USER))?.tokenVersion, 3);
  assert.equal(reads.length, 2, 'first request: the newest columns fail, the next set answers');
  reads.length = 0;
  assert.equal((await lookup(USER))?.tokenVersion, 3);
  assert.equal(reads.length, 1, 'next request: one read');
  assert.doesNotMatch(reads[0]!, /access/);

  // Signing out everywhere bumps token_version: the very next request sees it.
  state.row = { ...state.row, token_version: 4 };
  assert.equal((await lookup(USER))?.tokenVersion, 4, 'the row is read every time');
  // A deleted account is gone on the next request.
  const row = state.row;
  state.row = null;
  assert.equal(await lookup(USER), null);
  state.row = row;

  // A failure that is not a missing column teaches nothing and is not hidden.
  state.fail = '57014';
  await assert.rejects(lookup(USER), /user lookup failed \(57014\)/);
  state.fail = undefined;
  reads.length = 0;
  await lookup(USER);
  assert.equal(reads.length, 1, 'still remembered');

  // Migration 007 is applied while the server runs: found once the memory runs out.
  state.has = () => true;
  state.row = { ...state.row, access: 'member' };
  now += COLUMN_SET_TTL_MS - 1;
  assert.equal((await lookup(USER))?.access, undefined, 'inside the window the older columns are still read');
  now += 1;
  reads.length = 0;
  assert.equal((await lookup(USER))?.access, 'member');
  assert.match(reads[0]!, /access/);
  reads.length = 0;
  await lookup(USER);
  assert.equal(reads.length, 1, 'the newest set needs no memory');
});

test('B6: on a database with every column there is one read per request, as before', async () => {
  const { client, reads } = fakeUsers({ has: () => true, row: { id: USER, apple_user_id: 'a', email: null, token_version: 1, access: 'waitlisted' } });
  const lookup = userLookupWith(client);
  for (let i = 0; i < 3; i++) assert.equal((await lookup(USER))?.access, 'waitlisted');
  assert.equal(reads.length, 3);
  const none = userLookupWith(fakeUsers({ has: () => true, row: null }).client);
  assert.equal(await none(USER), null, 'no row is no user');
});

// ── B7 ──────────────────────────────────────────────────────────────────────

test('B7: firstEpisode asks the four independent questions together and reads raw_content once', async () => {
  const db = await freshDatabase();
  try {
    await createAgentSpendLedger(db);
    await db.exec('ALTER TABLE podcast_episodes ADD COLUMN IF NOT EXISTS audio_path TEXT');
    const user = await insertUser(db);
    await db.query(`UPDATE users SET access = 'member' WHERE id = $1`, [user]);
    const real = pgliteQuery(db) as unknown as PodcastDbClient;
    const started: string[] = [];
    let open = 0, most = 0;
    /** Counts reads, and how many were in flight at once (each answer is held back one turn of the event loop). */
    const watched = (builder: unknown): unknown => (builder && typeof builder === 'object' ? new Proxy(builder, { get(target, key, receiver) {
      const value = Reflect.get(target, key, receiver);
      if (typeof value !== 'function') return value;
      if (key !== 'then') return (...args: unknown[]) => watched(value.apply(target, args));
      return (ok: (v: unknown) => unknown, fail: (e: unknown) => unknown) => {
        open += 1; most = Math.max(most, open);
        return new Promise((r) => setImmediate(r)).then(() => value.call(target, (v: unknown) => { open -= 1; return v; })).then(ok, fail);
      };
    } }) : builder);
    const counting = { from(table: string) { started.push(table); return watched(real.from(table)); } } as PodcastDbClient;
    const store = supabasePodcastStore(counting);
    const now = Date.parse('2026-11-16T12:00:00.000Z');

    assert.deepEqual(await store.firstEpisode!(user, now), { state: 'none' }, 'nothing sent yet: nothing is being made');
    await db.query(`INSERT INTO raw_content (user_id, content_type, content, created_at) VALUES ($1, 'journal_entry', 'words', '2026-11-16T11:00:00Z')`, [user]);
    started.length = 0; most = 0;
    assert.deepEqual(await store.firstEpisode!(user, now), { state: 'making' });
    assert.deepEqual([...started].sort(), ['podcast_episodes', 'raw_content', 'spend_ledger', 'spend_ledger', 'users'], 'five reads (it was six), raw_content once (it was twice)');
    assert.equal(most, 4, 'four of them wait together: two waits where there were five');

    // The quiet answer still needs the newest arrival, from that same one read.
    await db.query(`INSERT INTO spend_ledger (user_id, at, kind, usd, model) VALUES ($1, '2026-11-16T11:30:00Z', 'first_episode_try', 0, 'quiet_week')`, [user]);
    started.length = 0;
    assert.deepEqual(await store.firstEpisode!(user, now), { state: 'quiet' });
    assert.equal(started.filter((t) => t === 'raw_content').length, 1);
    await db.query(`INSERT INTO raw_content (user_id, content_type, content, created_at) VALUES ($1, 'journal_entry', 'more', '2026-11-16T11:45:00Z')`, [user]);
    assert.deepEqual(await store.firstEpisode!(user, now), { state: 'making' }, 'something arrived after the quiet mark');

    // Order of judgement is unchanged: someone who may not have episodes is `none` even when a later read fails.
    await db.query(`UPDATE users SET access = 'waitlisted' WHERE id = $1`, [user]);
    const brokenLedger = supabasePodcastStore({ from: (table: string) => real.from(table === 'spend_ledger' ? 'missing_spend_ledger' : table) } as PodcastDbClient);
    assert.deepEqual(await brokenLedger.firstEpisode!(user, now), { state: 'none' });
    await db.query(`UPDATE users SET access = 'member' WHERE id = $1`, [user]);
    await assert.rejects(brokenLedger.firstEpisode!(user, now), /podcasts first episode failed/);
  } finally {
    await db.close();
  }
});

// ── B8 ──────────────────────────────────────────────────────────────────────

/** Two connections; `a` holds data. Counts the per-connection probes and the one-read calls. */
function fakeSources(rpc: (() => Promise<{ data: unknown; error: { code?: string } | null }>) | null) {
  const calls = { probes: 0, rpc: 0 };
  const db: SourceDbClient = {
    ...(rpc ? { rpc: (() => { calls.rpc += 1; return rpc(); }) as SourceDbClient['rpc'] } : {}),
    from(table) {
      return { upsert: async () => ({ data: null, error: null }), select() {
        let connection = '';
        const q: SourceFilter = {
          eq(column, value) { if (column === 'connection_id') connection = String(value); return q; },
          in: () => q, is: () => q, limit: () => q,
          then(ok, fail) {
            if (table === 'integration_connections') {
              return Promise.resolve({ data: ['a', 'b'].map((id) => ({ id, provider_id: `p-${id}`, status: 'connected', disconnected_at: null, integration_sync_states: null, integration_jobs: [] })), error: null }).then(ok, fail);
            }
            calls.probes += 1;
            return Promise.resolve({ data: connection === 'a' ? [{ id: 'item' }] : [], error: null }).then(ok, fail);
          },
        };
        return q;
      } };
    },
  };
  return { db, calls };
}
const hasData = (list: { id: string; hasData: boolean }[]) => Object.fromEntries(list.map((c) => [c.id, c.hasData]));

test('B8: one read says which connections hold data; without it, or when it fails, each connection is probed as before', async () => {
  const one = fakeSources(async () => ({ data: ['a'], error: null }));
  assert.deepEqual(hasData(await supabaseSourceStore(one.db).connections(USER)), { a: true, b: false });
  assert.deepEqual(one.calls, { probes: 0, rpc: 1 }, 'no per-connection probe');

  const none = fakeSources(null);
  assert.deepEqual(hasData(await supabaseSourceStore(none.db).connections(USER)), { a: true, b: false });
  assert.deepEqual(none.calls, { probes: 2, rpc: 0 }, 'a client with no rpc: the old way');

  // Migration 047 not applied yet (no such function), the brain's tables missing (the function answers null),
  // an answer of the wrong shape, a thrown call: the same list, by probes.
  for (const answer of [
    async () => ({ data: null, error: { code: 'PGRST202' } }),
    async () => ({ data: null, error: null }),
    async () => ({ data: [1, 2], error: null }),
    async () => { throw new Error('socket'); },
  ]) {
    const f = fakeSources(answer as never);
    assert.deepEqual(hasData(await supabaseSourceStore(f.db).connections(USER)), { a: true, b: false });
    assert.deepEqual(f.calls, { probes: 2, rpc: 1 });
  }

  // A missing function is not asked for on every page load, and is found once it exists.
  let applied = false, now = 9_000_000;
  const later = fakeSources(async () => (applied ? { data: ['a'], error: null } : { data: null, error: { code: 'PGRST202' } }));
  const store = supabaseSourceStore(later.db, { now: () => now });
  await store.connections(USER); await store.connections(USER); await store.connections(USER);
  assert.deepEqual(later.calls, { probes: 6, rpc: 1 });
  applied = true;
  now += NO_FUNCTION_TTL_MS;
  assert.deepEqual(hasData(await store.connections(USER)), { a: true, b: false });
  assert.deepEqual(later.calls, { probes: 6, rpc: 2 });
});
