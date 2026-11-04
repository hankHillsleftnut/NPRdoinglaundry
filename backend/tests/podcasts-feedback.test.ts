/**
 * BE.episode-feedback: POST /v2/episodes/:id/feedback (contract 03 §5), against
 * a real Postgres (PGlite: root 004's podcast_episodes, brain 100's
 * episode_feedback, migration 032's give_episode_feedback), with the door
 * suite and the scope's own tests: create / replay / mismatch, ownership and
 * readiness, the stored row's shape, bad bodies and a log with no words.
 */
import assert from 'node:assert/strict';
import test, { before } from 'node:test';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { asServiceRole, freshDatabase, type PGlite } from './support/database.js';
import { createAgentFeedbackTable } from './support/agent-tables.js';
import { pgliteRpc } from './support/pglite-rpc.js';
import { doorSuite } from './support/door-suite.js';
import { startHarness, type Harness } from './support/harness.js';
import { createV2Router } from '../src/doors/router.js';
import { feedbackHash, supabaseFeedbackStore, type FeedbackStore } from '../src/podcasts/feedback.js';

const FIXTURES = join(__dirname, '..', '..', 'docs', 'team', 'contracts', 'fixtures', '03');
const json = (name: string) => JSON.parse(readFileSync(join(FIXTURES, name), 'utf8')) as Record<string, unknown>;
const request = json('feedback.request.json') as { clientFeedbackId: string; verdict: string; text: string; given: string };
const response = json('feedback.response.json') as { data: { feedback: { id: string; verdict: string; createdAt: string } } };
const mismatch = json('error.idempotency_mismatch.json');

const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const USER_EPISODE = '00000000-0000-4000-8000-000000000501';
const OTHER_EPISODE = '00000000-0000-4000-8000-000000000599';
const MAKING_EPISODE = '00000000-0000-4000-8000-000000000502';
/** Words that must never reach a log line. */
const SECRET = 'secret-words-never-logged';
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

let db: PGlite;
let feedback: FeedbackStore;
let h: Harness;

async function insertEpisode(id: string, userId: string, status = 'ready'): Promise<void> {
  await db.query(
    `INSERT INTO podcast_episodes (id, user_id, title, script, outline, generation_type, status) VALUES ($1, $2, 'the slow week', 'Welcome back.', '{}', 'weekly', $3)`,
    [id, userId, status],
  );
}
const rows = async (userId?: string) =>
  (await db.query<{ id: string; feedback_text: string; rating: number | null; source: string; processed: boolean; metadata: Record<string, unknown>; episode_id: string }>(
    `SELECT id, feedback_text, rating, source, processed, metadata, episode_id FROM episode_feedback ${userId ? 'WHERE user_id = $1' : ''} ORDER BY created_at`,
    userId ? [userId] : [],
  )).rows;

before(async () => {
  db = await freshDatabase();
  await createAgentFeedbackTable(db);
  const rpc = pgliteRpc(db);
  const real = supabaseFeedbackStore(rpc);
  feedback = { give: (a) => asServiceRole(db, () => real.give(a)) };
  for (const id of [USER, OTHER]) await db.query(`INSERT INTO users (id, apple_user_id, access) VALUES ($1, $2, 'member')`, [id, `apple-${id}`]);
  await insertEpisode(USER_EPISODE, USER);
  await insertEpisode(OTHER_EPISODE, OTHER);
  await insertEpisode(MAKING_EPISODE, USER, 'generating');
  h = await startHarness({ episodeFeedback: feedback });
});
test.after(() => h.close());

/** The fixture's feedback as the first send stored it (the suite's sends are its replays; its setup runs before every test). */
async function storeFixtureFeedback(): Promise<void> {
  await db.query(
    `INSERT INTO episode_feedback (id, user_id, episode_id, feedback_text, source, processed, metadata, created_at) VALUES ($1, $2, $3, $4, 'manual', false, $5, $6) ON CONFLICT (id) DO NOTHING`,
    [response.data.feedback.id, USER, USER_EPISODE, request.text,
      JSON.stringify({ client_feedback_id: request.clientFeedbackId, verdict: request.verdict, request_hash: feedbackHash(USER_EPISODE, request.verdict, request.text, request.given) }),
      response.data.feedback.createdAt],
  );
}

const path = (id = USER_EPISODE) => `/v2/episodes/${id}/feedback`;

doorSuite({
  method: 'POST', path: path(), bucket: 'write',
  validBody: request,
  invalid: { body: { ...request, given: 'shouted' } },
  headers: { 'Idempotency-Key': request.clientFeedbackId },
  otherUsersThing: () => path(OTHER_EPISODE),
  pathFor: (userId) => path(userId === OTHER ? OTHER_EPISODE : USER_EPISODE),
  setup: () => storeFixtureFeedback(),
  v2Router: (door, deps) => createV2Router(door, { ...deps, podcasts: { podcasts: { library: () => Promise.reject(new Error('unused')) }, briefs: { listBeforeCreated: () => Promise.reject(new Error('unused')) }, feedback } }),
  expect: () => response.data,
});

// ── The scope's tests ────────────────────────────────────────────────────────

const code = (body: unknown) => (body as { error?: { code?: string } }).error?.code;
let uid = 0;
async function person(): Promise<{ id: string; auth: Record<string, string>; episode: string }> {
  const n = String(++uid).padStart(12, '0');
  const id = `55555555-5555-4555-8555-${n}`;
  await db.query(`INSERT INTO users (id, apple_user_id, access) VALUES ($1, $2, 'member')`, [id, `apple-${id}`]);
  const episode = `00000000-0000-4000-8000-${n}`;
  await insertEpisode(episode, id);
  return { id, auth: { Authorization: `Bearer ${h.asUser(id)}` }, episode };
}
const newId = () => `66666666-6666-4666-8666-${String(++uid).padStart(12, '0')}`;
const send = (p: { auth: Record<string, string>; episode: string }, body: Record<string, unknown>, key?: string) =>
  h.request('POST', path(p.episode), body, { ...p.auth, 'Idempotency-Key': key ?? String(body.clientFeedbackId) });

test('(a) the fixture request: 201 in the response fixture shape', async () => {
  const p = await person();
  const res = await send(p, { ...request, clientFeedbackId: newId() });
  assert.equal(res.status, 201, JSON.stringify(res.body));
  const fb = (res.body as { data: { feedback: { id: string; verdict: string; createdAt: string } } }).data.feedback;
  assert.deepEqual(Object.keys(fb).sort(), Object.keys(response.data.feedback).sort());
  assert.match(fb.id, UUID);
  assert.equal(fb.verdict, 'more');
  assert.equal(new Date(fb.createdAt).toISOString(), fb.createdAt);
});

test('(b) the same key and body again: 200, the same id, one row', async () => {
  const p = await person();
  const body = { clientFeedbackId: newId(), verdict: 'less', text: 'too long', given: 'typed' };
  const first = await send(p, body);
  const again = await send(p, { ...body, text: '  too long  ' });
  assert.equal(first.status, 201);
  assert.equal(again.status, 200);
  assert.deepEqual(again.body, first.body);
  assert.equal((await rows(p.id)).length, 1);
});

test('(c) the same key with different words, verdict or given: 409 idempotency_mismatch', async () => {
  const p = await person();
  const body = { clientFeedbackId: newId(), verdict: 'more', text: 'good', given: 'typed' };
  assert.equal((await send(p, body)).status, 201);
  const res = await send(p, { ...body, text: 'different' });
  assert.equal(res.status, 409);
  assert.deepEqual(res.body, mismatch);
  assert.equal((await send(p, { ...body, verdict: 'less' })).status, 409);
  assert.equal((await send(p, { ...body, given: 'voice' })).status, 409);
  assert.equal((await rows(p.id)).length, 1);
});

test('(d) another person\'s episode, a missing one and one not ready: not_found, no row', async () => {
  const p = await person();
  const before = (await rows()).length;
  for (const id of [OTHER_EPISODE, MAKING_EPISODE, '00000000-0000-4000-8000-000000009999']) {
    const body = { clientFeedbackId: newId(), verdict: 'more', given: 'tap' };
    const res = await h.request('POST', path(id), body, { ...p.auth, 'Idempotency-Key': body.clientFeedbackId });
    assert.equal(res.status, 404);
    assert.equal(code(res.body), 'not_found');
  }
  assert.equal((await rows()).length, before);
});

test('(e) verdict-only is processed, text-only is not; rating stays null; source and metadata', async () => {
  const p = await person();
  const tap = { clientFeedbackId: newId(), verdict: 'more', given: 'tap' };
  const typed = { clientFeedbackId: newId(), text: 'say more about walks', given: 'typed' };
  const voice = { clientFeedbackId: newId(), verdict: 'less', text: 'spoken', given: 'voice' };
  const r1 = await send(p, tap);
  const r2 = await send(p, typed);
  assert.equal((r1.body as { data: { feedback: { verdict: unknown } } }).data.feedback.verdict, 'more');
  assert.equal((r2.body as { data: { feedback: { verdict: unknown } } }).data.feedback.verdict, null);
  await send(p, voice);
  const [a, b, c] = await rows(p.id);
  assert.deepEqual([a!.feedback_text, a!.processed, a!.rating, a!.source, a!.metadata.verdict], ['', true, null, 'tap', 'more']);
  assert.deepEqual([b!.feedback_text, b!.processed, b!.rating, b!.source, b!.metadata.verdict], ['say more about walks', false, null, 'manual', undefined]);
  assert.deepEqual([c!.processed, c!.source], [false, 'voice']);
  assert.equal(a!.metadata.client_feedback_id, tap.clientFeedbackId);
  assert.equal(typeof a!.metadata.request_hash, 'string');
  assert.equal(a!.episode_id, p.episode);
});

test('(f) neither verdict nor text, key != id, unknown field, bad text: invalid_request, no row', async () => {
  const p = await person();
  const id = newId();
  const bad: Array<[Record<string, unknown>, string?]> = [
    [{ clientFeedbackId: id, given: 'tap' }],
    [{ clientFeedbackId: id, verdict: 'more', given: 'tap' }, newId()],
    [{ clientFeedbackId: id, verdict: 'more', given: 'tap', extra: 1 }],
    [{ clientFeedbackId: id, text: '   ', given: 'typed' }],
    [{ clientFeedbackId: id, text: 'x'.repeat(2001), given: 'typed' }],
    [{ clientFeedbackId: id, verdict: 'sideways', given: 'tap' }],
    [{ clientFeedbackId: 'not-a-uuid', verdict: 'more', given: 'tap' }],
  ];
  for (const [body, key] of bad) {
    const res = await send(p, body, key);
    assert.equal(res.status, 400, JSON.stringify(body).slice(0, 60));
    assert.equal(code(res.body), 'invalid_request');
  }
  const noKey = await h.request('POST', path(p.episode), { clientFeedbackId: id, verdict: 'more', given: 'tap' }, p.auth);
  assert.equal(noKey.status, 400);
  assert.equal((await rows(p.id)).length, 0);
  // Upper-case key and id are the same key.
  const upper = await send(p, { clientFeedbackId: id.toUpperCase(), verdict: 'more', given: 'tap' }, id);
  assert.equal(upper.status, 201);
  const edge = await send(p, { clientFeedbackId: newId(), text: 'x'.repeat(2000), given: 'typed' });
  assert.equal(edge.status, 201);
});

test('(h) no log line contains the text', async () => {
  const p = await person();
  const body = { clientFeedbackId: newId(), verdict: 'more', text: SECRET, given: 'typed' };
  assert.equal((await send(p, body)).status, 201);
  assert.equal((await send(p, { ...body, text: `${SECRET} again` })).status, 409);
  assert.equal((await send(p, body)).status, 200);
  const mine = h.logLines.filter((l) => l.includes('episodes.feedback'));
  assert.ok(mine.length >= 3, 'the door logged');
  assert.equal(h.logLines.some((l) => l.includes(SECRET)), false);
  assert.ok(mine.some((l) => l.includes('"events":1')));
});
