/**
 * BE3.x.ep: GET /v2/episodes/:id, one episode in the legacy shape (contract
 * 03 §3), against a real Postgres (PGlite: root migration 004's
 * podcast_episodes plus the brain's audio_path), with the door suite and the
 * scope's own tests: own episode with and without audio, another person's id
 * and rows not ready answer not_found, the script split, the 1-hour link, the
 * column list and a log line with no words.
 */
import assert from 'node:assert/strict';
import test, { before } from 'node:test';
import { freshDatabase, type PGlite } from './support/database.js';
import { createAgentPodcastColumns } from './support/agent-tables.js';
import { pgliteQuery } from './support/pglite-query.js';
import { doorSuite } from './support/door-suite.js';
import { startHarness, type Harness } from './support/harness.js';
import { createV2Router } from '../src/doors/router.js';
import { supabaseBriefStore } from '../src/briefs/store.js';
import { supabaseSignAudio, SIGNED_AUDIO_TTL_SECONDS, type SignAudio, type SigningClient } from '../src/briefs/audio.js';
import { EPISODE_DETAIL_COLUMNS, inOwnFolder, PODCAST_AUDIO_BUCKET, supabasePodcastStore, type PodcastDbClient, type PodcastStore } from '../src/podcasts/store.js';
import { EpisodeByIdOut, legacyLines, type Episode } from '../src/podcasts/episode-map.js';
import { scriptLineSpans, scriptLines, sentences } from '../src/podcasts/split.js';

const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const USER_EPISODE = '00000000-0000-4000-8000-000000000401';
const OTHER_EPISODE = '00000000-0000-4000-8000-000000000499';
/** Words that must never reach a log line. */
const SECRET = 'secret-words-never-logged';
const SCRIPT = `Welcome back. Dr. Ames said the week would be slow.\n\nIt wasn't, e.g. on Tuesday. ${SECRET} stayed in.`;
const SCRIPT_LINES = ['Welcome back.', 'Dr. Ames said the week would be slow.', 'It wasn\'t, e.g. on Tuesday.', `${SECRET} stayed in.`];

let db: PGlite;
let h: Harness;
/** Every path the test signer was asked to sign. */
const signed: string[] = [];
let refuseSigning = false;
const signAudio: SignAudio = (path, nowMs) => {
  signed.push(path);
  if (refuseSigning) return Promise.resolve(null);
  return Promise.resolve({ url: `https://storage.test/${PODCAST_AUDIO_BUCKET}/${path}?token=t`, expiresAt: new Date(nowMs + SIGNED_AUDIO_TTL_SECONDS * 1000).toISOString() });
};
/** Every line the store logged about an episode without audio. */
const storeLog: string[] = [];
/** Every select string the store sent. */
const selects: string[] = [];
let podcasts: PodcastStore;

type Ep = { id?: string; title?: string; status?: string; script?: string; description?: string | null; audio?: string | null; audioUrl?: string | null; type?: string; seconds?: number | null; metadata?: unknown };
async function insertEpisode(userId: string, e: Ep = {}): Promise<string> {
  const { rows } = await db.query<{ id: string }>(
    `INSERT INTO podcast_episodes (id, user_id, title, description, script, outline, generation_type, status, episode_number, duration_seconds, created_at, covers_period_start, covers_period_end, audio_path, audio_url, metadata)
     VALUES (COALESCE($1::uuid, uuid_generate_v4()), $2, $3, $4, $5, $6, $7, $8, 3, $9, '2027-01-14T16:00:02.114Z', '2027-01-01T00:00:00Z', '2027-01-14T00:00:00Z', $10, $11, $12) RETURNING id`,
    [e.id ?? null, userId, e.title ?? 'the slow week', e.description === undefined ? 'a week about slowing down.' : e.description,
      e.script ?? SCRIPT, JSON.stringify({ plan: SECRET }), e.type ?? 'weekly', e.status ?? 'ready',
      e.seconds === undefined ? 240 : e.seconds, e.audio === undefined ? `podcasts/${userId}/episode.mp3` : e.audio, e.audioUrl ?? null,
      JSON.stringify(e.metadata === undefined ? { word_count: 18 } : e.metadata)],
  );
  return rows[0]!.id;
}

/** The PGlite client, recording every select string. */
function recording(client: PodcastDbClient): PodcastDbClient {
  return { from: (table) => { const t = client.from(table); return { ...t, select: (cols) => { selects.push(cols); return t.select(cols); } }; } };
}

before(async () => {
  db = await freshDatabase();
  await createAgentPodcastColumns(db);
  podcasts = supabasePodcastStore(recording(pgliteQuery(db)), { signAudio, log: (line) => storeLog.push(line) });
  for (const id of [USER, OTHER]) await db.query(`INSERT INTO users (id, apple_user_id) VALUES ($1, $2)`, [id, `apple-${id}`]);
  await insertEpisode(USER, { id: USER_EPISODE });
  await insertEpisode(OTHER, { id: OTHER_EPISODE, title: 'not yours' });
  h = await startHarness({ podcasts });
});
test.after(() => h.close());

const NOW = 1_800_000_000_000;
const userEpisode = (): Episode => ({
  id: USER_EPISODE, kind: 'weekly', number: 3, title: 'the slow week', durationSeconds: 240, timing: 'estimated',
  createdAt: '2027-01-14T16:00:02.114Z', coversFrom: '2027-01-01', coversTo: '2027-01-14', hasAudio: true,
  madeFrom: [], chapters: [],
  lines: SCRIPT_LINES.map((text, index) => ({ index, text, chapterIndex: -1, register: 'craft' as const })),
  claims: [],
  audio: {
    url: `https://storage.test/podcast-audio/podcasts/${USER}/episode.mp3?token=t`,
    expiresAt: new Date(NOW + 3600 * 1000).toISOString(), durationSeconds: 240, mimeType: 'audio/mpeg',
  },
});

doorSuite({
  method: 'GET', path: `/v2/episodes/${USER_EPISODE}`, bucket: 'read',
  invalid: { query: 'audio=please' },
  otherUsersThing: () => `/v2/episodes/${OTHER_EPISODE}`,
  pathFor: (userId) => `/v2/episodes/${userId === OTHER ? OTHER_EPISODE : USER_EPISODE}`,
  v2Router: (door, deps) => createV2Router(door, { ...deps, podcasts: { podcasts, briefs: supabaseBriefStore(pgliteQuery(db)) } }),
  now: NOW,
  expect: () => ({ episode: userEpisode() }),
});

// ── The scope's tests ────────────────────────────────────────────────────────

const code = (body: unknown) => (body as { error?: { code?: string } }).error?.code;
let uid = 0;
async function person(): Promise<{ id: string; auth: Record<string, string> }> {
  const id = `55555555-5555-4555-8555-${String(++uid).padStart(12, '0')}`;
  await db.query(`INSERT INTO users (id, apple_user_id) VALUES ($1, $2)`, [id, `apple-${id}`]);
  return { id, auth: { Authorization: `Bearer ${h.asUser(id)}` } };
}
const get = (auth: Record<string, string>, id: string) => h.request('GET', `/v2/episodes/${id}`, undefined, auth);
async function episode(auth: Record<string, string>, id: string): Promise<Episode> {
  const res = await get(auth, id);
  assert.equal(res.status, 200, JSON.stringify(res.body));
  return EpisodeByIdOut.parse((res.body as { data: unknown }).data).episode;
}

test('own episode with audio: lines from the script, legacy fields, a link signed for the stored path', async () => {
  const p = await person();
  const id = await insertEpisode(p.id, { audio: `podcasts/${p.id}/one.mp3` });
  signed.length = 0;
  const e = await episode(p.auth, id);
  assert.deepEqual(e.lines.map((l) => l.text), SCRIPT_LINES);
  assert.ok(e.lines.every((l, i) => l.index === i && l.chapterIndex === -1 && l.register === 'craft' && l.startSeconds === undefined && l.claimId === undefined));
  assert.deepEqual([e.chapters, e.claims, e.madeFrom], [[], [], []]);
  assert.equal(e.timing, 'estimated');
  assert.equal(e.hasAudio, true);
  assert.equal(e.audio?.mimeType, 'audio/mpeg');
  assert.equal(e.audio?.durationSeconds, 240);
  assert.deepEqual(signed, [`podcasts/${p.id}/one.mp3`], 'the row\'s own path, signed once');
  assert.equal(e.description, undefined, 'a description only when there are no lines');
});

test('own episode without audio: no audio key, hasAudio false, nothing signed', async () => {
  const p = await person();
  const id = await insertEpisode(p.id, { audio: null });
  signed.length = 0;
  const res = await get(p.auth, id);
  assert.equal(res.status, 200);
  const raw = (res.body as { data: { episode: Record<string, unknown> } }).data.episode;
  assert.equal('audio' in raw, false);
  assert.equal(raw.hasAudio, false);
  assert.deepEqual(signed, []);
});

test('a row without audio_path signs the path inside its old public audio_url, as the brain does', async () => {
  const p = await person();
  const id = await insertEpisode(p.id, { audio: null, audioUrl: `https://x.supabase.co/storage/v1/object/public/podcast-audio/podcasts/${p.id}/old%20one.mp3?t=1` });
  signed.length = 0;
  const e = await episode(p.auth, id);
  assert.deepEqual(signed, [`podcasts/${p.id}/old one.mp3`]);
  assert.equal(e.hasAudio, true);
  // A URL that is not this bucket's public URL is no audio.
  const other = await insertEpisode(p.id, { audio: null, audioUrl: 'https://elsewhere.test/a.mp3' });
  signed.length = 0;
  assert.equal((await episode(p.auth, other)).hasAudio, false);
  assert.deepEqual(signed, []);
});

test('a path outside the owner\'s own folder is never signed (words only)', async () => {
  const p = await person();
  const id = await insertEpisode(p.id, { audio: `podcasts/${OTHER}/theirs.mp3` });
  signed.length = 0;
  const e = await episode(p.auth, id);
  assert.deepEqual(signed, []);
  assert.equal(e.hasAudio, false);
  assert.equal(e.audio, undefined);
  // The id as a file name is not the folder.
  const named = await insertEpisode(p.id, { audio: `podcasts/${OTHER}/${p.id}` });
  assert.equal((await episode(p.auth, named)).hasAudio, false);
});

test('a stored path that tries to leave the caller\'s folder is never signed, however it is written', async () => {
  const p = await person();
  const me = p.id;
  const bad = [
    `podcasts/${me}/../${OTHER}/x.mp3`,
    `podcasts/${me}/../../brief-audio/${OTHER}/b.mp3`,
    `podcasts/${me}/%2e%2e/${OTHER}/x.mp3`,
    `podcasts/${me}/%2e%2e`,
    `podcasts/${me}/%252e%252e`,
    `podcasts/${me}/..`,
    `podcasts/${me}/.`,
    `podcasts/${me}/x.mp3#/${me}/y`,
    `podcasts/${OTHER}/x.mp3#/${me}/y`,
    `podcasts/${me}/x.mp3?/../${OTHER}`,
    `podcasts/${me}\\..\\${OTHER}\\x.mp3`,
    `podcasts//${me}/x.mp3`,
    `podcasts/${me}//x.mp3`,
    `podcasts/${me}/`,
    `podcasts/${me}/sub/x.mp3`,
    `other/${me}/x.mp3`,
    `${me}/x.mp3`,
    `/podcasts/${me}/x.mp3`,
    `podcasts/${OTHER}/x.mp3`,
  ];
  for (const path of bad) {
    assert.equal(inOwnFolder(path, me), false, path);
    const id = await insertEpisode(me, { audio: path });
    signed.length = 0;
    const e = await episode(p.auth, id);
    assert.deepEqual(signed, [], path);
    assert.equal(e.hasAudio, false, path);
    assert.equal(e.audio, undefined, path);
  }
  // An old public URL whose encoded path decodes into a traversal is refused after decoding.
  for (const tail of [`podcasts/${me}/..%2F..%2F${OTHER}%2Fx.mp3`, `podcasts/${me}/x.mp3%23/${me}/y`, `podcasts/${me}/%252e%252e%2Fx.mp3`]) {
    const id = await insertEpisode(me, { audio: null, audioUrl: `https://x.supabase.co/storage/v1/object/public/podcast-audio/${tail}` });
    signed.length = 0;
    assert.equal((await episode(p.auth, id)).hasAudio, false, tail);
    assert.deepEqual(signed, [], tail);
  }
  // What the brain writes still signs.
  assert.equal(inOwnFolder(`podcasts/${me}/0b6f1c2e-run.mp3`, me), true);
  assert.equal(inOwnFolder(`podcasts/${me.toUpperCase()}/run.mp3`, me), true);
});

test('storage refusing the link reads as words only, never hasAudio without audio', async () => {
  const p = await person();
  const id = await insertEpisode(p.id);
  refuseSigning = true;
  try {
    const e = await episode(p.auth, id);
    assert.equal(e.hasAudio, false);
    assert.equal(e.audio, undefined);
    assert.equal(e.lines.length, SCRIPT_LINES.length);
  } finally {
    refuseSigning = false;
  }
});

// ── P.load-audio (F113/B7): why an episode answers without audio ──────────────

test('an episode without audio says which way: no file, a refused path, or storage not signing', async () => {
  const p = await person();
  const lastDoorLine = () => JSON.parse(h.logLines[h.logLines.length - 1]!) as Record<string, unknown>;
  const cases: Array<{ name: string; audio: string | null; refuse: boolean; reason: string; failures: number | undefined }> = [
    // the brain made the episode without storing audio: nothing failed here, so the door counts no failure
    { name: 'no file', audio: null, refuse: false, reason: 'no_file', failures: undefined },
    { name: 'refused path', audio: `podcasts/${OTHER}/theirs.mp3`, refuse: false, reason: 'path_refused', failures: 1 },
    { name: 'not signed', audio: `podcasts/${p.id}/gone.mp3`, refuse: true, reason: 'not_signed', failures: 1 },
  ];
  for (const c of cases) {
    const id = await insertEpisode(p.id, { audio: c.audio });
    storeLog.length = 0;
    refuseSigning = c.refuse;
    try {
      const found = await podcasts.episode!(p.id, id, NOW);
      assert.equal(found?.audio, null, c.name);
      assert.equal(found?.noAudio, c.reason, c.name);
      assert.deepEqual(storeLog, [`[podcasts] episode answered without audio (${c.reason})`], c.name);
      storeLog.length = 0;
      const e = await episode(p.auth, id);
      assert.equal(e.hasAudio, false, c.name);
      assert.equal(e.audio, undefined, c.name);
      const line = lastDoorLine();
      assert.equal(line.door, 'episodes.get', c.name);
      assert.equal(line.failures, c.failures, c.name);
      // the reason is a code: never the episode's id, its path, the person's id or a word of it
      const logged = storeLog.join('\n');
      for (const secret of [id, p.id, OTHER, 'gone.mp3', 'theirs.mp3', SECRET, 'the slow week']) assert.ok(!logged.includes(secret), `${c.name}: ${secret}`);
    } finally {
      refuseSigning = false;
    }
  }
});

test('an episode with audio logs no reason and counts no failure', async () => {
  const p = await person();
  const id = await insertEpisode(p.id);
  storeLog.length = 0;
  const found = await podcasts.episode!(p.id, id, NOW);
  assert.ok(found?.audio);
  assert.equal(found?.noAudio, undefined);
  const e = await episode(p.auth, id);
  assert.equal(e.hasAudio, true);
  assert.deepEqual(storeLog, []);
  const line = JSON.parse(h.logLines[h.logLines.length - 1]!) as Record<string, unknown>;
  assert.equal(line.failures, undefined);
});

test('an empty script gives no lines and the description in their place', async () => {
  const p = await person();
  const id = await insertEpisode(p.id, { script: '  \n\n ' });
  const e = await episode(p.auth, id);
  assert.deepEqual(e.lines, []);
  assert.equal(e.description, 'a week about slowing down.');
});

// ── BE.episode-times: line start times from the brain's stored word timings ──

/** The brain's `metadata.timings` for a script: every word's char offset, `perWord` seconds apart. */
function timingsFor(script: string, perWord: number): { v: 1; words: Array<[number, number]> } {
  const words: Array<[number, number]> = [];
  let i = 0;
  for (const m of script.matchAll(/\S+/g)) words.push([m.index, i++ * perWord]);
  return { v: 1, words };
}

test('an episode with stored timings returns startSeconds on every line, in order', async () => {
  const p = await person();
  // SCRIPT's lines begin at words 0, 2, 10 and 15 (see SCRIPT_LINES); 1.25 s a word.
  const id = await insertEpisode(p.id, { metadata: { word_count: 18, timings: timingsFor(SCRIPT, 1.25) } });
  const e = await episode(p.auth, id);
  assert.deepEqual(e.lines.map((l) => l.text), SCRIPT_LINES, 'the same lines as before');
  assert.deepEqual(e.lines.map((l) => l.startSeconds), [0, 2.5, 12.5, 18.75]);
  assert.ok(e.lines.every((l, i) => l.index === i && l.chapterIndex === -1 && l.register === 'craft' && l.claimId === undefined));
  assert.equal(e.timing, 'estimated', 'the measured flag is another bite');
  assert.deepEqual([e.chapters, e.claims], [[], []]);
  // A field the brain adds later beside `v` and `words` (a script hash, a model id) does not null the timings: `v: 1` is the version signal.
  const added = await insertEpisode(p.id, { metadata: { timings: { ...timingsFor(SCRIPT, 1.25), scriptHash: 'abc', model: 'eleven_v3' } } });
  assert.deepEqual((await episode(p.auth, added)).lines.map((l) => l.startSeconds), [0, 2.5, 12.5, 18.75], 'unknown keys are stripped, not refused');
  // Only the timings leave the row's metadata: the select names that one path, never the whole column.
  assert.equal(EPISODE_DETAIL_COLUMNS.split(',').filter((c) => c.includes('metadata')).join(), 'timings:metadata->timings');
});

test('no timings or a malformed timings value returns lines without startSeconds', async () => {
  const p = await person();
  const malformed: unknown[] = [
    { word_count: 18 },
    { timings: null },
    { timings: 'soon' },
    { timings: { v: 2, words: [[0, 0]] } },
    { timings: { v: 1 } },
    { timings: { v: 1, words: 'none' } },
    { timings: { v: 1, words: [[0, 0], ['two', 1]] } },
    { timings: { v: 1, words: [[0, -1]] } },
    { timings: { v: 1, words: [[0]] } },
    { timings: { v: 1, words: [[0, 0, 0]] } },
    // Well formed but unusable: a line with no word at or after its offset, or times that go backwards (all or nothing).
    { timings: { v: 1, words: [[0, 0]] } },
    { timings: { v: 1, words: timingsFor(SCRIPT, 1).words.map(([at, s]): [number, number] => [at, at === 53 ? 0.5 : s]) } },
    { timings: { v: 1, words: [] } },
  ];
  const before = h.logLines.length;
  for (const metadata of malformed) {
    const id = await insertEpisode(p.id, { metadata });
    const e = await episode(p.auth, id);
    assert.deepEqual(e.lines.map((l) => l.text), SCRIPT_LINES, JSON.stringify(metadata));
    assert.ok(e.lines.every((l) => !('startSeconds' in l)), JSON.stringify(metadata));
  }
  const noMetadata = await insertEpisode(p.id, { metadata: null });
  assert.ok((await episode(p.auth, noMetadata)).lines.every((l) => !('startSeconds' in l)));
  assert.ok(!h.logLines.slice(before).join('\n').includes('timings'), 'a malformed value is never logged');
});

test('another person\'s id answers exactly what a missing id answers: not_found, nothing signed', async () => {
  const p = await person();
  const theirs = await insertEpisode(OTHER);
  signed.length = 0;
  const other = await get(p.auth, theirs);
  const missing = await get(p.auth, '00000000-0000-4000-8000-0000000004ff');
  assert.equal(other.status, 404);
  assert.equal(code(other.body), 'not_found');
  assert.deepEqual(other.body, missing.body, 'existence never leaks');
  assert.equal(other.status, missing.status);
  assert.deepEqual(signed, [], 'another person\'s audio is never signed');
});

test('a first episode is stored and comes out as kind "first"', async () => {
  // BE.first-kind: migration 029 lets the row in; the episode door names it `first` (contract 03 §1).
  const p = await person();
  const id = await insertEpisode(p.id, { type: 'first' });
  const e = await episode(p.auth, id);
  assert.equal(e.kind, 'first');
  assert.equal(e.number, 3);
  assert.equal(e.hasAudio, true);
  // `milestone` is not in the contract and stays unknown.
  const milestone = await insertEpisode(p.id, { type: 'milestone' });
  assert.equal((await episode(p.auth, milestone)).kind, 'unknown');
});

test('generating and failed episodes are not_found, even to their owner', async () => {
  const p = await person();
  for (const status of ['generating', 'failed']) {
    const id = await insertEpisode(p.id, { status });
    const res = await get(p.auth, id);
    assert.equal(res.status, 404, status);
    assert.equal(code(res.body), 'not_found', status);
  }
});

test('an id that is not a UUID is invalid_request, before any read', async () => {
  const p = await person();
  selects.length = 0;
  for (const bad of ['42', 'not-an-id', `${USER_EPISODE}x`]) {
    const res = await get(p.auth, bad);
    assert.equal(res.status, 400, bad);
    assert.equal(code(res.body), 'invalid_request', bad);
  }
  assert.deepEqual(selects, []);
});

test('the select string is closed: never the embedding or the outline', async () => {
  const p = await person();
  const id = await insertEpisode(p.id);
  selects.length = 0;
  await episode(p.auth, id);
  assert.deepEqual(selects, [EPISODE_DETAIL_COLUMNS]);
  for (const cols of selects) {
    assert.ok(!cols.includes('*'));
    assert.ok(!/embedding|outline/.test(cols), cols);
  }
});

test('the log line: door, user, status, ms, line count; never a word, a title or the path', async () => {
  const p = await person();
  const id = await insertEpisode(p.id, { title: `title ${SECRET}`, audio: `podcasts/${p.id}/path-${SECRET}.mp3`, type: 'milestone' });
  const before = h.logLines.length;
  await episode(p.auth, id);
  await get(p.auth, OTHER_EPISODE);
  const mine = h.logLines.slice(before).map((l) => JSON.parse(l) as Record<string, unknown>).filter((l) => l.door === 'episodes.get');
  assert.equal(mine.length, 2);
  assert.equal(mine[0]!.userId, p.id);
  assert.equal(mine[0]!.status, 200);
  assert.equal(typeof mine[0]!.ms, 'number');
  assert.equal(mine[0]!.events, SCRIPT_LINES.length, 'the line count');
  assert.equal(mine[0]!.nulledFields, 1, 'one unknown kind');
  assert.equal(mine[1]!.status, 404);
  const all = h.logLines.join('\n');
  for (const word of [SECRET, 'Welcome', 'Ames', 'milestone', OTHER_EPISODE]) assert.ok(!all.includes(word), `${word} in the log`);
});

test('a store without the episode method fails closed: internal, never a 404', async () => {
  const lone = await startHarness({ podcasts: { library: () => Promise.resolve([]) } });
  try {
    const res = await lone.request('GET', `/v2/episodes/${USER_EPISODE}`, undefined, { Authorization: `Bearer ${lone.asUser(USER)}` });
    assert.equal(res.status, 500);
    assert.equal(code(res.body), 'internal');
  } finally {
    await lone.close();
  }
});

test('the default signer signs in podcast-audio for one hour, with the store\'s own storage client', async () => {
  const calls: Array<{ bucket: string; path: string; ttl: number }> = [];
  const storage: SigningClient['storage'] = {
    from: (bucket) => ({
      createSignedUrl: (path, ttl) => {
        calls.push({ bucket, path, ttl });
        return Promise.resolve({ data: { signedUrl: `https://s.test/${bucket}/${path}?token=x` }, error: null });
      },
    }),
  };
  const p = await person();
  const id = await insertEpisode(p.id, { audio: `podcasts/${p.id}/default.mp3` });
  const store = supabasePodcastStore(Object.assign(pgliteQuery(db), { storage }));
  const found = await store.episode!(p.id, id, NOW);
  assert.deepEqual(calls, [{ bucket: 'podcast-audio', path: `podcasts/${p.id}/default.mp3`, ttl: 3600 }]);
  assert.equal(found?.audio?.expiresAt, new Date(NOW + 3600 * 1000).toISOString(), 'expires one hour after the response');
  // And not anyone else's, through the store directly.
  assert.equal(await store.episode!(p.id, OTHER_EPISODE, NOW), null);
});

test('the brief signer keeps the brief bucket by default', async () => {
  const buckets: string[] = [];
  const sign = supabaseSignAudio({ storage: { from: (b) => { buckets.push(b); return { createSignedUrl: () => Promise.resolve({ data: { signedUrl: 'https://s.test/x' }, error: null }) }; } } }, () => undefined);
  await sign('x.mp3', NOW);
  assert.deepEqual(buckets, ['brief-audio']);
});

// ── The split ────────────────────────────────────────────────────────────────

test('split: paragraphs then sentences, whitespace collapsed', () => {
  assert.deepEqual(scriptLines('One.  Two!\nStill two? Three.\r\n\r\nFour'), ['One.', 'Two!', 'Still two?', 'Three.', 'Four']);
  assert.deepEqual(scriptLines(''), []);
  assert.deepEqual(scriptLines('\n\n  \n'), []);
});

test('split: abbreviations, short forms and initials stay inside a sentence', () => {
  assert.deepEqual(sentences('You saw dr. Patel on monday. It helped.'), ['You saw dr. Patel on monday.', 'It helped.']);
  assert.deepEqual(sentences('Small things, e.g. the walk, i.e. the habit. Then sleep.'), ['Small things, e.g. the walk, i.e. the habit.', 'Then sleep.']);
  assert.deepEqual(sentences('Mrs. Lee and J. Smith met at 7 a.m. on site.'), ['Mrs. Lee and J. Smith met at 7 a.m. on site.']);
  assert.deepEqual(sentences('You slept 7.5 hours. Good.'), ['You slept 7.5 hours.', 'Good.']);
  const started = performance.now();
  assert.deepEqual(sentences(`${'.'.repeat(50_000)}x`), [`${'.'.repeat(50_000)}x`]);
  assert.deepEqual(sentences(`wait${'?'.repeat(50_000)} then.`), [`wait${'?'.repeat(50_000)}`, 'then.']);
  assert.ok(performance.now() - started < 500, 'a long run of terminators is linear');
  assert.deepEqual(sentences('you slept more than i. then monday came.'), ['you slept more than i.', 'then monday came.'], '"i" is a word, not an initial');
});

test('split: closing quotes and brackets stay with their sentence; ellipses end one', () => {
  assert.deepEqual(sentences('You wrote "enough." Then you stopped.'), ['You wrote "enough."', 'Then you stopped.']);
  assert.deepEqual(sentences('(A quiet week.) And then... Monday.'), ['(A quiet week.)', 'And then...', 'Monday.']);
  assert.deepEqual(sentences('Really?! Yes.'), ['Really?!', 'Yes.']);
});

test('split: spans carry each line\'s offset in the original script, through collapsed whitespace and CRLF', () => {
  const script = '  One.  Two!\r\nStill two? Three.\r\n\r\n\tFour\n\n';
  const spans = scriptLineSpans(script);
  assert.deepEqual(spans.map((s) => s.text), scriptLines(script));
  assert.deepEqual(spans.map((s) => script.slice(s.at, s.at + s.text.length)), ['One.', 'Two!', 'Still two?', 'Three.', 'Four'], 'every offset points at its own first word');
  assert.deepEqual(spans.map((s) => s.at), [2, 8, 14, 25, 36]);
  assert.deepEqual(scriptLineSpans(''), []);
  assert.deepEqual(scriptLineSpans('\n\n  \n'), []);
  // One CRLF mid-sentence is one line break, never a paragraph gap (CR then LF).
  assert.deepEqual(scriptLineSpans('First\r\nsecond. Third.'), [{ text: 'First second.', at: 0 }, { text: 'Third.', at: 15 }]);
  assert.deepEqual(scriptLineSpans('First\rsecond.\r\rThird.'), [{ text: 'First second.', at: 0 }, { text: 'Third.', at: 15 }], 'a lone CR still breaks and pairs');
  const spaced = 'ab   cd.  ef  gh.';
  assert.deepEqual(scriptLineSpans(spaced), [{ text: 'ab cd.', at: 0 }, { text: 'ef gh.', at: 10 }]);
});

test('lines with timings: the first word at or after each offset, two decimals, all or nothing', () => {
  const script = 'one. two.\n\nthree.';
  const lines = legacyLines(script, { v: 1, words: [[0, 0.004], [5, 1.2349], [11, 7.995]] });
  assert.deepEqual(lines.map((l) => l.startSeconds), [0, 1.23, 8]);
  assert.deepEqual(lines.map((l) => l.text), ['one.', 'two.', 'three.']);
  // A word inside the line (never before it) still lights the line; order of the stored words does not matter.
  assert.deepEqual(legacyLines(script, { v: 1, words: [[12, 9], [6, 2], [1, 1]] }).map((l) => l.startSeconds), [1, 2, 9]);
  // A line whose first word lies beyond the next line's start is unmatched: no line gets a time.
  assert.ok(legacyLines(script, { v: 1, words: [[0, 0], [11, 7]] }).every((l) => !('startSeconds' in l)));
  // Times going backwards: none.
  assert.ok(legacyLines(script, { v: 1, words: [[0, 2], [5, 1], [11, 7]] }).every((l) => !('startSeconds' in l)));
  // Equal times are not backwards.
  assert.deepEqual(legacyLines(script, { v: 1, words: [[0, 2], [5, 2], [11, 2]] }).map((l) => l.startSeconds), [2, 2, 2]);
  assert.deepEqual(legacyLines(script, null), legacyLines(script));
  assert.deepEqual(legacyLines('', { v: 1, words: [[0, 0]] }), []);
});

test('lines keep the order and index of the script', () => {
  assert.deepEqual(legacyLines('one. two.\n\nthree.'), [
    { index: 0, text: 'one.', chapterIndex: -1, register: 'craft' },
    { index: 1, text: 'two.', chapterIndex: -1, register: 'craft' },
    { index: 2, text: 'three.', chapterIndex: -1, register: 'craft' },
  ]);
});
