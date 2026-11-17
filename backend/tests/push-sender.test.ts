/**
 * Change 52 (F157): the sender, against a real Postgres (PGlite, migration 046)
 * with a fake Apple and a fake brain. Each test proves one promise:
 * one push per episode, at most one a day, never at night, off means off,
 * dead tokens go, a wrong key never deletes a token, nothing personal is logged.
 */
import assert from 'node:assert/strict';
import test, { before } from 'node:test';
import { applyMigration, asServiceRole, freshDatabase, insertUser, type PGlite } from './support/database.js';
import { createAgentBriefTables } from './support/agent-tables.js';
import { pgliteRpc } from './support/pglite-rpc.js';
import { supabasePushStore, type PushStore } from '../src/push/store.js';
import { createPushSender, type Teaser } from '../src/push/sender.js';
import { firstEpisodeWords, plainWords, payloadFor, wordsFit } from '../src/push/words.js';
import type { ApnsDevice, ApnsNote, ApnsResult } from '../src/push/apns.js';

const LA = 'America/Los_Angeles';
/** 14:00 on Saturday 14 Nov 2026 in Los Angeles. */
const DAY = Date.parse('2026-11-14T22:00:00.000Z');
/** 23:30 the same Saturday in Los Angeles. */
const NIGHT = Date.parse('2026-11-15T07:30:00.000Z');
const MORNING = Date.parse('2026-11-15T16:00:00.000Z');
const HOUR = 3600_000;

let db: PGlite;
let store: PushStore;
function asService<T extends object>(s: T): T {
  return Object.fromEntries(Object.entries(s).map(([k, fn]) => [k, (...a: unknown[]) => asServiceRole(db, () => (fn as (...x: unknown[]) => Promise<unknown>)(...a))])) as T;
}
before(async () => {
  db = await freshDatabase();
  await createAgentBriefTables(db);
  store = asService(supabasePushStore(pgliteRpc(db)));
});

let seq = 0;
const newToken = () => (++seq).toString(16).padStart(64, 'c');
async function person(zone: string | null = LA, devices = 1): Promise<{ id: string; tokens: string[] }> {
  const id = await insertUser(db);
  await db.query(`UPDATE users SET time_zone = $2, daily_brief_enabled = true WHERE id = $1`, [id, zone]);
  const tokens: string[] = [];
  for (let i = 0; i < devices; i++) {
    const t = newToken();
    tokens.push(t);
    await db.query(`INSERT INTO devices (token, environment, user_id) VALUES ($1, 'production', $2)`, [t, id]);
  }
  return { id, tokens };
}
async function episode(userId: string, readyAt: number, seconds = 720, type: 'weekly' | 'first' = 'weekly'): Promise<string> {
  const { rows } = await db.query<{ id: string }>(
    `INSERT INTO podcast_episodes (user_id, title, script, status, duration_seconds, created_at, generation_type) VALUES ($1, 'a private title', 'a private script', 'ready', $2, $3, $4) RETURNING id`,
    [userId, seconds, new Date(readyAt).toISOString(), type]);
  return rows[0]!.id;
}
async function brief(userId: string, readyAt: number): Promise<string> {
  const { rows } = await db.query<{ id: string }>(
    `INSERT INTO daily_briefs (user_id, brief_date, kind, through_line, audio_status, audio_duration_seconds, audio_updated_at)
     VALUES ($1, $2, 'brief', 'private words', 'ready', 240, $3) RETURNING id`,
    [userId, new Date(readyAt).toISOString().slice(0, 10), new Date(readyAt).toISOString()]);
  return rows[0]!.id;
}
const logRows = async (userId: string) => (await db.query<{ kind: string; status: string; reason: string | null; title: string; body: string; words: string; local_day: string | null; ref_id: string }>(
  `SELECT kind, status, reason, title, body, words, local_day::text, ref_id FROM notification_log WHERE user_id = $1 ORDER BY created_at, kind`, [userId])).rows;

interface World { clock: { now: number }; sent: Array<{ device: ApnsDevice; note: ApnsNote }>; teaserCalls: Array<{ userId: string; kind: string; id: string }>; lines: string[]; reported: unknown[]; tick: () => Promise<void>; apns: (d: ApnsDevice) => ApnsResult; teaser: () => Promise<Teaser> }
function world(now: number): World {
  const w: World = {
    clock: { now }, sent: [], teaserCalls: [], lines: [], reported: [],
    apns: () => ({ outcome: 'sent', status: 200, reason: null }),
    teaser: async () => ({ title: 'you moved one meeting twice', body: 'both times you wrote the same word about it.', source: 'model' }),
    tick: async () => {},
  };
  const sender = createPushSender({
    store,
    apns: { send: async (device, note) => { w.sent.push({ device, note }); return w.apns(device); }, close: () => {} },
    teaser: async (userId, kind, id) => { w.teaserCalls.push({ userId, kind, id }); return w.teaser(); },
    now: () => w.clock.now,
    log: (l) => w.lines.push(l),
    report: (e) => w.reported.push(e),
  });
  w.tick = () => sender.tick();
  return w;
}

test('a ready episode becomes one push with the written words, the link and Apple\'s headers; a second tick sends nothing', async () => {
  const p = await person(LA, 2);
  const ep = await episode(p.id, DAY - 60_000);
  const w = world(DAY);
  await w.tick();
  assert.equal(w.sent.length, 2, 'both phones');
  assert.deepEqual(w.sent.map((s) => s.device.token).sort(), [...p.tokens].sort());
  const { note } = w.sent[0]!;
  const payload = note.payload as { aps: Record<string, unknown>; r: Record<string, unknown> };
  assert.deepEqual(payload.aps.alert, { title: 'you moved one meeting twice', body: 'both times you wrote the same word about it.' });
  assert.equal(payload.aps['mutable-content'], 1);
  assert.equal(payload.aps.category, 'EPISODE_READY');
  assert.equal(payload.aps['thread-id'], 'episode');
  assert.equal(payload.r.kind, 'episodeReady');
  assert.equal(payload.r.v, 2);
  assert.equal(payload.r.refId, ep);
  assert.equal(payload.r.link, `retrospect://episode/${ep}`);
  assert.equal(note.collapseId, 'episodeReady-2026-11-14');
  assert.equal(note.expiresAt, DAY - 60_000 + 48 * HOUR);
  assert.deepEqual(w.teaserCalls, [{ userId: p.id, kind: 'episode', id: ep }]);
  assert.deepEqual((await logRows(p.id)).map((r) => [r.kind, r.status, r.words, r.local_day]), [['episodeReady', 'sent', 'model', '2026-11-14']]);

  await w.tick();
  w.clock.now += 5 * HOUR;
  await w.tick();
  assert.equal(w.sent.length, 2, 'one push per episode, however many ticks');
  assert.equal(w.teaserCalls.length, 1, 'and the words are written once');
});

test('at night it waits: nothing goes at 23:30, and it goes at 08:00 with that day\'s date', async () => {
  const p = await person();
  await episode(p.id, NIGHT - 60_000);
  const w = world(NIGHT);
  await w.tick();
  assert.equal(w.sent.length, 0);
  assert.deepEqual((await logRows(p.id)).map((r) => r.status), ['queued']);
  w.clock.now = MORNING - 60_000;
  await w.tick();
  assert.equal(w.sent.length, 0, '07:59 is still night');
  w.clock.now = MORNING;
  await w.tick();
  assert.equal(w.sent.length, 1);
  assert.deepEqual((await logRows(p.id)).map((r) => [r.status, r.local_day]), [['sent', '2026-11-15']]);
});

test('at most one a day: with an episode and a brief both ready, the episode goes and the brief is dropped', async () => {
  const p = await person();
  await brief(p.id, DAY - 120_000);
  const ep = await episode(p.id, DAY - 60_000);
  const w = world(DAY);
  await w.tick();
  assert.equal(w.sent.length, 1);
  assert.equal((w.sent[0]!.note.payload as { r: { refId: string } }).r.refId, ep);
  assert.deepEqual((await logRows(p.id)).map((r) => [r.kind, r.status, r.reason]).sort(), [['briefReady', 'dropped', 'one_a_day'], ['episodeReady', 'sent', null]]);
});

test('at most one a day: an episode that lands after today\'s push waits for tomorrow 08:00; a second brief is dropped', async () => {
  const p = await person();
  const first = await brief(p.id, DAY - 60_000);
  const w = world(DAY);
  await w.tick();
  assert.equal(w.sent.length, 1);
  const ep = await episode(p.id, DAY + HOUR);
  w.clock.now = DAY + HOUR + 60_000;
  await w.tick();
  assert.equal(w.sent.length, 1, 'today is taken');
  assert.deepEqual((await logRows(p.id)).map((r) => [r.kind, r.status]), [['briefReady', 'sent'], ['episodeReady', 'queued']]);
  w.clock.now = MORNING;
  await w.tick();
  assert.equal(w.sent.length, 2);
  assert.equal((w.sent[1]!.note.payload as { r: { refId: string } }).r.refId, ep);
  assert.notEqual(first, ep);
});

test('the database itself refuses a second claim for the same person and day', async () => {
  const p = await person();
  const a = await asServiceRole(db, () => db.query<{ id: string }>(`SELECT push_enqueue($1, 'episodeReady', gen_random_uuid(), 't', 'b', 'plain', 'queued', NULL, now(), now() + interval '1 day') AS id`, [p.id]));
  const b = await asServiceRole(db, () => db.query<{ id: string }>(`SELECT push_enqueue($1, 'briefReady', gen_random_uuid(), 't', 'b', 'plain', 'queued', NULL, now(), now() + interval '1 day') AS id`, [p.id]));
  assert.equal(await store.claim(a.rows[0]!.id, '2026-11-14'), true);
  assert.equal(await store.claim(b.rows[0]!.id, '2026-11-14'), false);
  assert.equal(await store.claim(a.rows[0]!.id, '2026-11-14'), false, 'and a row is claimed once');
  assert.equal(await store.claim(b.rows[0]!.id, '2026-11-15'), true);
});

test('off means off: no words are written and nothing is sent; switching off after it is queued drops it too', async () => {
  const off = await person();
  await asServiceRole(db, () => db.query(`SELECT notification_preferences_set($1, NULL, false, NULL, NULL)`, [off.id]));
  await episode(off.id, DAY - 60_000);
  const late = await person();
  await episode(late.id, NIGHT - 60_000);
  const w = world(NIGHT);
  await w.tick();
  assert.deepEqual(w.teaserCalls.map((c) => c.userId), [late.id], 'the brain is never asked for someone who turned it off');
  assert.deepEqual((await logRows(off.id)).map((r) => [r.status, r.reason, r.title, r.body]), [['dropped', 'off', '', '']]);
  await asServiceRole(db, () => db.query(`SELECT notification_preferences_set($1, NULL, false, NULL, NULL)`, [late.id]));
  w.clock.now = MORNING;
  await w.tick();
  assert.equal(w.sent.length, 0);
  assert.deepEqual((await logRows(late.id)).map((r) => [r.status, r.reason]), [['dropped', 'off']]);
});

test('no phone, no row; no known zone, no push (never a guess that could land at night)', async () => {
  const noPhone = await person(LA, 0);
  await episode(noPhone.id, DAY - 60_000);
  const noZone = await person(null);
  await episode(noZone.id, DAY - 60_000);
  const w = world(DAY);
  await w.tick();
  assert.equal(w.sent.length, 0);
  assert.deepEqual(await logRows(noPhone.id), []);
  assert.deepEqual((await logRows(noZone.id)).map((r) => [r.status, r.reason]), [['dropped', 'no_zone']]);
});

test('the brain not answering sends the plain line, never nothing and never an error', async () => {
  const p = await person();
  await episode(p.id, DAY - 60_000, 700);
  const w = world(DAY);
  w.teaser = async () => { throw new Error('brain down: private words'); };
  await w.tick();
  assert.equal(w.sent.length, 1);
  assert.deepEqual((w.sent[0]!.note.payload as { aps: { alert: unknown } }).aps.alert, plainWords('episodeReady', 12));
  assert.deepEqual((await logRows(p.id)).map((r) => [r.status, r.words]), [['sent', 'plain']]);
  assert.ok(!w.lines.join('\n').includes('private'));
});

test('words that break the size rules are never sent: the plain line goes instead', async () => {
  const p = await person();
  await episode(p.id, DAY - 60_000);
  const w = world(DAY);
  w.teaser = async () => ({ title: 'x'.repeat(41), body: 'fine', source: 'model' });
  await w.tick();
  assert.deepEqual((w.sent[0]!.note.payload as { aps: { alert: { title: string } } }).aps.alert.title, 'your episode is ready');
  assert.deepEqual((await logRows(p.id)).map((r) => [r.words, r.title, r.body]), [['plain', '', '']], 'and the words are blanked once it has gone (L7)');
});

test('a dead token is removed and the other phone still gets it; a wrong topic or key removes nothing', async () => {
  const p = await person(LA, 2);
  await episode(p.id, DAY - 60_000);
  const w = world(DAY);
  w.apns = (d) => (d.token === p.tokens[0] ? { outcome: 'remove', status: 410, reason: 'Unregistered' } : { outcome: 'sent', status: 200, reason: null });
  await w.tick();
  const left = (await db.query<{ token: string }>(`SELECT token FROM devices WHERE user_id = $1`, [p.id])).rows.map((r) => r.token);
  assert.deepEqual(left, [p.tokens[1]]);
  assert.deepEqual((await logRows(p.id)).map((r) => r.status), ['sent']);

  const q = await person(LA, 2);
  await episode(q.id, DAY - 30_000);
  w.apns = () => ({ outcome: 'config', status: 400, reason: 'DeviceTokenNotForTopic' });
  await w.tick();
  assert.equal((await db.query(`SELECT 1 FROM devices WHERE user_id = $1`, [q.id])).rows.length, 2, 'our mistake never deletes their tokens');
  assert.deepEqual((await logRows(q.id)).map((r) => [r.status, r.reason, r.local_day]), [['queued', 'apns_config', null]], 'it waits for the key or topic to be fixed');
  assert.equal(w.reported.length, 1, 'and it is reported once, not per phone');
  // fixed half an hour later: it goes, once
  w.apns = () => ({ outcome: 'sent', status: 200, reason: null });
  const before = w.sent.length;
  w.clock.now += 10 * 60_000;
  await w.tick();
  assert.equal(w.sent.length, before, 'not before the wait is over');
  w.clock.now += 21 * 60_000;
  await w.tick();
  assert.equal(w.sent.length, before + 2);
  assert.deepEqual((await logRows(q.id)).map((r) => [r.status, r.local_day]), [['sent', '2026-11-14']]);
});

test('Apple saying "later" keeps the push for 15 minutes on, and all tokens dead ends it', async () => {
  const p = await person();
  await episode(p.id, DAY - 60_000);
  const w = world(DAY);
  w.apns = () => ({ outcome: 'retry', status: 503, reason: 'ServiceUnavailable' });
  await w.tick();
  assert.deepEqual((await logRows(p.id)).map((r) => [r.status, r.reason]), [['queued', 'apns_retry']]);
  assert.equal(w.reported.length, 0);
  w.apns = () => ({ outcome: 'remove', status: 410, reason: 'Unregistered' });
  w.clock.now += 16 * 60_000;
  await w.tick();
  assert.deepEqual((await logRows(p.id)).map((r) => [r.status, r.reason, r.local_day]), [['failed', 'no_device', null]]);
  assert.equal((await db.query(`SELECT 1 FROM devices WHERE user_id = $1`, [p.id])).rows.length, 0);
});

test('a stale push is dropped, never sent late: an episode after 48 hours, a brief after its own day', async () => {
  const p = await person();
  await brief(p.id, NIGHT - 60_000); // made at 23:29 on Saturday: by 08:00 on Sunday it is yesterday's
  const w = world(NIGHT);
  await w.tick();
  w.clock.now = MORNING;
  await w.tick();
  assert.equal(w.sent.length, 0);
  assert.deepEqual((await logRows(p.id)).map((r) => [r.status, r.reason]), [['dropped', 'stale']]);
});

test('only what became ready in the last day is picked up: turning the sender on does not announce old episodes', async () => {
  const p = await person();
  await episode(p.id, DAY - 30 * HOUR);
  const w = world(DAY);
  await w.tick();
  assert.equal(w.sent.length, 0);
  assert.deepEqual(await logRows(p.id), []);
});

test('a send the server died in the middle of is failed by the sweep, never sent again', async () => {
  const p = await person();
  const { rows } = await asServiceRole(db, () => db.query<{ id: string }>(`SELECT push_enqueue($1, 'episodeReady', gen_random_uuid(), 't', 'b', 'plain', 'queued', NULL, $2, $3) AS id`, [p.id, new Date(DAY).toISOString(), new Date(DAY + 48 * HOUR).toISOString()]));
  assert.equal(await store.claim(rows[0]!.id, '2026-11-14'), true);
  await db.query(`UPDATE notification_log SET claimed_at = $2 WHERE id = $1`, [rows[0]!.id, new Date(DAY - HOUR).toISOString()]);
  const w = world(DAY);
  await w.tick();
  assert.equal(w.sent.length, 0);
  assert.deepEqual((await logRows(p.id)).map((r) => [r.status, r.reason, r.local_day, r.title]), [['failed', 'interrupted', '2026-11-14', '']], 'it keeps its day: it may have arrived (M2)');
  // so nothing else goes to this person today
  await brief(p.id, DAY - 60_000);
  await w.tick();
  assert.equal(w.sent.length, 0);
  assert.deepEqual((await logRows(p.id)).map((r) => [r.kind, r.status, r.reason]).sort(), [['briefReady', 'dropped', 'one_a_day'], ['episodeReady', 'failed', 'interrupted']]);
});

test('M1: when Apple never answers a request that left, the push is not sent again and the day stays taken', async () => {
  const p = await person(LA, 2);
  await episode(p.id, DAY - 60_000);
  const w = world(DAY);
  w.apns = () => ({ outcome: 'unknown', status: 0, reason: 'no answer' });
  await w.tick();
  assert.equal(w.sent.length, 2);
  assert.deepEqual((await logRows(p.id)).map((r) => [r.status, r.reason, r.local_day]), [['failed', 'interrupted', '2026-11-14']]);
  w.apns = () => ({ outcome: 'sent', status: 200, reason: null });
  for (const later of [16 * 60_000, 3 * HOUR]) {
    w.clock.now = DAY + later;
    await w.tick();
  }
  assert.equal(w.sent.length, 2, 'never a second try');
  await brief(p.id, DAY + 3 * HOUR);
  w.clock.now = DAY + 3 * HOUR + 60_000;
  await w.tick();
  assert.equal(w.sent.length, 2, 'and nothing else today');
});

test('L2: the claim itself re-reads the switch: off in the last second means not claimed', async () => {
  const p = await person();
  const { rows } = await asServiceRole(db, () => db.query<{ id: string }>(`SELECT push_enqueue($1, 'episodeReady', gen_random_uuid(), 't', 'b', 'plain', 'queued', NULL, now(), now() + interval '1 day') AS id`, [p.id]));
  await asServiceRole(db, () => db.query(`SELECT notification_preferences_set($1, NULL, false, NULL, NULL)`, [p.id]));
  assert.equal(await store.claim(rows[0]!.id, '2026-11-14'), false);
  await asServiceRole(db, () => db.query(`SELECT notification_preferences_set($1, NULL, true, NULL, NULL)`, [p.id]));
  assert.equal(await store.claim(rows[0]!.id, '2026-11-14'), true);
});

test('L9: a brief gives way only once the episode has really gone; if the episode fails, the brief still goes today', async () => {
  const p = await person();
  await brief(p.id, DAY - 120_000);
  await episode(p.id, DAY - 60_000);
  const w = world(DAY);
  let calls = 0;
  // Apple says "later" to the first send (the episode) and takes everything after it
  w.apns = () => (++calls === 1 ? { outcome: 'retry', status: 503, reason: 'ServiceUnavailable' } : { outcome: 'sent', status: 200, reason: null });
  await w.tick();
  assert.deepEqual((await logRows(p.id)).map((r) => [r.kind, r.status]).sort(), [['briefReady', 'queued'], ['episodeReady', 'queued']], 'the brief was not dropped for an episode that did not go');
  await w.tick();
  assert.deepEqual((await logRows(p.id)).map((r) => [r.kind, r.status, r.reason]).sort(), [['briefReady', 'sent', null], ['episodeReady', 'queued', 'apns_retry']]);
});

test('L8: a brief is announced only while the person\'s daily brief is on', async () => {
  const p = await person();
  await db.query(`UPDATE users SET daily_brief_enabled = false WHERE id = $1`, [p.id]);
  await brief(p.id, DAY - 60_000);
  const w = world(DAY);
  await w.tick();
  assert.equal(w.sent.length, 0);
  assert.deepEqual(await logRows(p.id), []);
});

test('L5: a wrong key is reported once an hour, not once a minute', async () => {
  const p = await person();
  const q = await person();
  await episode(p.id, DAY - 60_000);
  const w = world(DAY);
  w.apns = () => ({ outcome: 'auth', status: 403, reason: 'InvalidProviderToken' });
  await w.tick();
  await episode(q.id, DAY);
  w.clock.now = DAY + 5 * 60_000;
  await w.tick();
  w.clock.now = DAY + 31 * 60_000;
  await w.tick();
  assert.equal(w.reported.length, 1);
  w.clock.now = DAY + 62 * 60_000;
  await w.tick();
  assert.equal(w.reported.length, 2);
});

/** How many pushes one person's phones got (the database is shared by the tests, so a later tick can also send another test's rows). */
const sentTo = (w: World, p: { tokens: string[] }) => w.sent.filter((s) => p.tokens.includes(s.device.token)).length;
/** Rows compared without their order: two rows written in the same millisecond have no order of their own. */
const anyOrder = <T>(rows: T[]): string[] => rows.map((r) => JSON.stringify(r)).sort();

// ---- F361 (founder, 16 Nov): "As soon as it's ready, it should be pushed. Don't overcomplicate it." ----

test('F361: the first episode goes at once at 23:30, with the first-episode line, and the brain is not asked', async () => {
  const p = await person();
  const ep = await episode(p.id, NIGHT - 30_000, 180, 'first');
  const w = world(NIGHT);
  await w.tick();
  assert.equal(w.sent.length, 1, 'sent in the tick that found it, in quiet hours');
  const { note } = w.sent[0]!;
  const payload = note.payload as { aps: { alert: unknown }; r: Record<string, unknown> };
  assert.deepEqual(payload.aps.alert, { title: 'your first episode is ready', body: "it's made from what you told us. about 3 minutes, whenever you want it." });
  assert.equal(payload.r.refId, ep);
  assert.equal(payload.r.link, `retrospect://episode/${ep}`);
  assert.equal(note.collapseId, 'episodeReady-first');
  assert.equal(note.expiresAt, NIGHT - 30_000 + 48 * HOUR);
  assert.deepEqual(w.teaserCalls, [], 'no wait on a model');
  assert.deepEqual((await logRows(p.id)).map((r) => [r.kind, r.status, r.words, r.local_day, r.title]), [['episodeReady', 'sent', 'plain', null, '']], 'sent, no day taken, words blanked');
  await w.tick();
  w.clock.now = MORNING;
  await w.tick();
  assert.equal(sentTo(w, p), 1, 'once: not again in the morning');
});

test('F361: the first episode ignores the daily cap both ways: it goes after today\'s push, and does not use up the day', async () => {
  // Today's one push has already gone: the first episode still goes.
  const after = await person();
  await episode(after.id, DAY - 60_000);
  const w = world(DAY);
  await w.tick();
  assert.equal(w.sent.length, 1);
  await episode(after.id, DAY + 30 * 60_000, 180, 'first');
  w.clock.now = DAY + 31 * 60_000;
  await w.tick();
  assert.equal(w.sent.length, 2, 'the day was taken and it went anyway');
  assert.deepEqual(anyOrder((await logRows(after.id)).map((r) => [r.status, r.local_day])), anyOrder([['sent', '2026-11-14'], ['sent', null]]));

  // The first episode went first: the day's one push is still there for the brief.
  const before = await person();
  await episode(before.id, DAY - 60_000, 180, 'first');
  const w2 = world(DAY);
  await w2.tick();
  assert.equal(w2.sent.length, 1);
  await brief(before.id, DAY + 30 * 60_000);
  w2.clock.now = DAY + 31 * 60_000;
  await w2.tick();
  assert.equal(w2.sent.length, 2, 'the brief still has today');
  assert.deepEqual(anyOrder((await logRows(before.id)).map((r) => [r.kind, r.status, r.local_day])), anyOrder([['episodeReady', 'sent', null], ['briefReady', 'sent', '2026-11-14']]));
});

test('F361: every other push keeps its rules in the same tick: a weekly episode at night still waits for 08:00', async () => {
  const first = await person();
  await episode(first.id, NIGHT - 60_000, 180, 'first');
  const weekly = await person();
  await episode(weekly.id, NIGHT - 60_000);
  const both = await person();
  await episode(both.id, NIGHT - 60_000, 180, 'first');
  await episode(both.id, NIGHT - 50_000);
  const w = world(NIGHT);
  await w.tick();
  assert.deepEqual(w.sent.map((s) => s.device.token).sort(), [first.tokens[0], both.tokens[0]].sort(), 'only the two first episodes');
  assert.deepEqual((await logRows(weekly.id)).map((r) => r.status), ['queued']);
  assert.deepEqual(anyOrder((await logRows(both.id)).map((r) => [r.status, r.local_day])), anyOrder([['sent', null], ['queued', null]]), 'the first one went, the weekly one waits');
  w.clock.now = MORNING;
  await w.tick();
  assert.deepEqual([sentTo(w, first), sentTo(w, weekly), sentTo(w, both)], [1, 1, 2], 'the weekly ones go at 08:00, the first ones are not repeated');
  assert.deepEqual(anyOrder((await logRows(both.id)).map((r) => [r.status, r.local_day])), anyOrder([['sent', null], ['sent', '2026-11-15']]));
});

test('F361: the first episode needs no zone, but off is still off, no phone is no row, and a stale one is never sent', async () => {
  const noZone = await person(null);
  await episode(noZone.id, NIGHT - 60_000, 180, 'first');
  const off = await person();
  await asServiceRole(db, () => db.query(`SELECT notification_preferences_set($1, NULL, false, NULL, NULL)`, [off.id]));
  await episode(off.id, NIGHT - 60_000, 180, 'first');
  const noPhone = await person(LA, 0);
  await episode(noPhone.id, NIGHT - 60_000, 180, 'first');
  const w = world(NIGHT);
  await w.tick();
  assert.deepEqual(w.sent.map((s) => s.device.token), [noZone.tokens[0]]);
  assert.deepEqual((await logRows(off.id)).map((r) => [r.status, r.reason]), [['dropped', 'off']]);
  assert.deepEqual(await logRows(noPhone.id), []);

  // Apple says "later" for two days: it is dropped at 48 hours, not sent late.
  const slow = await person();
  await episode(slow.id, DAY - 60_000, 180, 'first');
  const w2 = world(DAY);
  w2.apns = () => ({ outcome: 'retry', status: 503, reason: 'ServiceUnavailable' });
  await w2.tick();
  assert.deepEqual((await logRows(slow.id)).map((r) => [r.status, r.reason]), [['queued', 'apns_retry']]);
  w2.apns = () => ({ outcome: 'sent', status: 200, reason: null });
  w2.clock.now = DAY + 49 * HOUR;
  await w2.tick();
  assert.equal(w2.sent.filter((s) => s.device.token === slow.tokens[0]).length, 1, 'only the refused try');
  assert.deepEqual((await logRows(slow.id)).map((r) => [r.status, r.reason]), [['dropped', 'stale']]);
});

test('F361: after Apple says "later" at night the first episode is tried again 15 minutes on, still at night', async () => {
  const p = await person();
  await episode(p.id, NIGHT - 60_000, 180, 'first');
  const w = world(NIGHT);
  w.apns = () => ({ outcome: 'retry', status: 503, reason: 'ServiceUnavailable' });
  await w.tick();
  w.apns = () => ({ outcome: 'sent', status: 200, reason: null });
  w.clock.now = NIGHT + 16 * 60_000;
  await w.tick();
  assert.equal(w.sent.length, 2);
  assert.deepEqual((await logRows(p.id)).map((r) => [r.status, r.local_day]), [['sent', null]]);
});

test('046 is safe to run again: rows and switches are kept, and the functions still answer anon with nothing', async () => {
  const p = await person();
  await episode(p.id, DAY - 60_000, 180, 'first');
  const w = world(DAY);
  await w.tick();
  await asServiceRole(db, () => db.query(`SELECT notification_preferences_set($1, false, NULL, NULL, NULL)`, [p.id]));
  await applyMigration(db, '046_push_send.sql');
  await applyMigration(db, '046_push_send.sql');
  assert.deepEqual((await logRows(p.id)).map((r) => [r.status, r.local_day]), [['sent', null]]);
  const { rows } = await asServiceRole(db, () => db.query<{ j: { briefReady: boolean; episodeReady: boolean } }>(`SELECT notification_preferences_json($1) AS j`, [p.id]));
  assert.deepEqual([rows[0]!.j.briefReady, rows[0]!.j.episodeReady], [false, true]);
  await db.query(`SET ROLE anon`);
  try {
    await assert.rejects(db.query(`SELECT push_due(now(), 1)`), /permission denied/);
    await assert.rejects(db.query(`SELECT push_claim(gen_random_uuid(), NULL)`), /permission denied/);
  } finally {
    await db.query(`RESET ROLE`);
  }
});

test('B94: the first-episode line says it is the first and never "your week"; the weekly line is unchanged', () => {
  for (const minutes of [null, 1, 3, 12]) {
    const w = firstEpisodeWords(minutes);
    assert.equal(w.title, 'your first episode is ready');
    assert.ok(!/week/.test(w.body) && !/week/.test(w.title));
    assert.ok(wordsFit(w), 'fits a banner');
  }
  assert.equal(firstEpisodeWords(1).body, "it's made from what you told us. about a minute, whenever you want it.");
  assert.equal(firstEpisodeWords(null).body, "it's made from what you told us. whenever you want it.");
  assert.deepEqual(plainWords('episodeReady', 12), { title: 'your episode is ready', body: "it's about your week. about 12 minutes, whenever you want it." });
});

test('the log lines are counts: no token, no id, no title, no words', async () => {
  const p = await person();
  const ep = await episode(p.id, DAY - 60_000);
  const w = world(DAY);
  await w.tick();
  const all = w.lines.join('\n');
  assert.match(all, /^\[push\] found=\d+ queued=\d+ sent=\d+ dropped=\d+ failed=\d+ tokens_removed=\d+ words_model=\d+ words_plain=\d+$/m);
  for (const secret of [p.id, ep, p.tokens[0]!, 'you moved one meeting', 'a private title']) assert.ok(!all.includes(secret), secret);
});

test('the payload matches contract 07\'s fixture shape and stays far under 4 KB', () => {
  const payload = payloadFor({ id: '9a1b2c3d-0001-4abc-8def-000000000002', kind: 'episodeReady', refId: 'e9d8c7b6-a5f4-4e3d-8c2b-1a0f9e8d7c6b', title: 'your week, in eleven minutes', body: 'it starts with the early mornings.' }, Date.parse('2026-10-25T09:00:00.000Z'));
  assert.deepEqual(payload, {
    aps: { alert: { title: 'your week, in eleven minutes', body: 'it starts with the early mornings.' }, 'mutable-content': 1, category: 'EPISODE_READY', 'thread-id': 'episode', 'interruption-level': 'active', sound: 'default', 'relevance-score': 0.8 },
    r: { v: 2, kind: 'episodeReady', id: '9a1b2c3d-0001-4abc-8def-000000000002', refId: 'e9d8c7b6-a5f4-4e3d-8c2b-1a0f9e8d7c6b', link: 'retrospect://episode/e9d8c7b6-a5f4-4e3d-8c2b-1a0f9e8d7c6b', sentAt: '2026-10-25T09:00:00.000Z' },
  });
  assert.ok(Buffer.byteLength(JSON.stringify(payload)) < 1024);
});
