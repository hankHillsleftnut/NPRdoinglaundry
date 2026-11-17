import { z } from 'zod';
import { createdKey, pageBeforeCreated, type BriefDbClient, type CreatedBefore } from '../briefs/store.js';
import { supabaseSignAudio, type SignAudio, type SigningClient } from '../briefs/audio.js';
import type { SignedLink } from '../briefs/map.js';

/**
 * Episodes in the shared database (BE3.x.lib): the brain's `podcast_episodes`
 * rows (root migration 004, `audio_path` from the brain's 154), read here
 * directly with named columns, so the podcasts tab keeps working when the
 * brain is down. Only `ready` rows, only the person's own.
 *
 * The column list is closed on purpose: never the outline or the embedding
 * (the legacy route ships both); the player reads the script, the description
 * and the metadata's word timings, nothing else of the metadata.
 * Errors carry the database code only: a message can carry row values.
 */

/** One ready `podcast_episodes` row, as the library reads it. */
export interface EpisodeRow {
  id: string;
  title: string;
  /** `weekly` | `on_demand` | `milestone` today; anything else is kept as given. */
  generationType: string | null;
  episodeNumber: number | null;
  durationSeconds: number | null;
  /** ISO 8601 UTC, ms (what the contract shows). */
  createdAt: string;
  /** `created_at` exactly as the database gave it, for paging. */
  createdKey: string;
  /** `YYYY-MM-DD` (UTC day of `covers_period_*`), or null. */
  coversFrom: string | null;
  coversTo: string | null;
  hasAudio: boolean;
}

/**
 * Where each word of the script starts, as the brain stores it in
 * `metadata.timings` (BR.timings): `[charStart into script, seconds into the audio]`.
 * Unknown keys are stripped, not refused: `v: 1` is the breaking-change signal,
 * so the brain can add fields beside `words` without nulling every episode's timings.
 */
export const Timings = z.object({
  v: z.literal(1),
  words: z.array(z.tuple([z.number().int().min(0), z.number().min(0)])),
});
export type Timings = z.infer<typeof Timings>;

/** One ready episode as the player reads it (BE3.x.ep): the library row plus the words. */
export interface EpisodeDetailRow extends EpisodeRow {
  /** The spoken script; read only to build `lines`, never logged. */
  script: string;
  /** The agent's one-line description; shown only when there are no lines. */
  description: string | null;
  /** The brain's word timings for `script`; null when none were stored or the value is not the known shape (never logged). */
  timings: Timings | null;
}

/**
 * Why an episode answers without an audio link (P.load-audio, F113/B7). The three look the same to the app
 * (words only) and are told apart here, for the log:
 *   `no_file`       the row has no audio path: the brain made the episode without storing audio (data);
 *   `path_refused`  the row's path is not `podcasts/<owner>/<file>`: never signed (data, or a brain bug);
 *   `not_signed`    storage would not sign the path: the object is missing, or the bucket or the service key
 *                   is wrong (data or environment; the signer logs storage's status code beside it).
 */
export type NoAudioReason = 'no_file' | 'path_refused' | 'not_signed';

/** An episode with its private audio link (null: no audio, and `noAudio` says which way). */
export interface EpisodeFound {
  row: EpisodeDetailRow;
  audio: SignedLink | null;
  /** Set exactly when `audio` is null. Optional so stores written before it (tests' fakes) still fit. */
  noAudio?: NoAudioReason;
}

/** The one log line for an episode without a link: the reason's code, never an id, a path or a title. */
export function noAudioLogLine(reason: NoAudioReason): string {
  return `[podcasts] episode answered without audio (${reason})`;
}

export type FirstEpisode = { state: 'making' } | { state: 'quiet' } | { state: 'none' };

export interface PodcastStore {
  /** First-run state from access, ready episodes and the brain's shared spend marks. Absent means none. */
  firstEpisode?(userId: string, nowMs: number): Promise<FirstEpisode>;
  /** Ready episodes, newest first by `created_at` then id, strictly after `before` when given; at most `limit`. */
  library(userId: string, before: CreatedBefore | null, limit: number): Promise<EpisodeRow[]>;
  /**
   * The person's own ready episode with this id, its audio signed for an hour
   * from `nowMs`; null for anyone else's, a missing id, or a row not `ready`.
   * Optional so a store built without it fails closed (`internal`) instead of 404ing.
   */
  episode?(userId: string, id: string, nowMs: number): Promise<EpisodeFound | null>;
}

/** The same supabase-js slice the brief store uses (tests answer it from PGlite). */
export type PodcastDbClient = BriefDbClient;

export const EPISODE_COLUMNS = 'id,title,generation_type,episode_number,duration_seconds,created_at,covers_period_start,covers_period_end,audio_path,audio_url';

/** The player's columns: the library's plus the script, description and only the word timings out of `metadata` (never the rest of it, the outline or the embedding). */
export const EPISODE_DETAIL_COLUMNS = `${EPISODE_COLUMNS},description,script,timings:metadata->timings`;

/** The brain's private episode audio bucket (BEA.7). */
export const PODCAST_AUDIO_BUCKET = 'podcast-audio';

/**
 * Where the row's audio lives, as the brain reads it (agent `audioPathOf`):
 * `audio_path`, else the path inside the old public `audio_url` (rows written
 * before migration 154's code, or missed by its backfill).
 */
export function audioPathOf(raw: Record<string, unknown>): string | null {
  if (typeof raw.audio_path === 'string' && raw.audio_path.length > 0) return raw.audio_path;
  if (typeof raw.audio_url !== 'string') return null;
  const m = /\/storage\/v1\/object\/public\/podcast-audio\/(.+)$/.exec(raw.audio_url);
  if (!m) return null;
  const path = m[1]!.split('?')[0]!;
  if (!path) return null;
  try { return decodeURIComponent(path); } catch { return path; }
}

/** A file name the brain writes (`<run>.mp3`): letters, digits, `_`, `-`, `.`, spaces; never `.`/`..`, `%`, `?`, `#`, `\\` or `/`. */
const SAFE_FILE = /^[A-Za-z0-9_][A-Za-z0-9_. -]*$/;

/**
 * Defence in depth: the service role can sign any object in the bucket, and
 * storage-js puts the path into the URL unescaped, so a path is signed only
 * when it is exactly `podcasts/<callerId>/<one safe file name>` (what the
 * brain writes, and always has). Checked on the decoded form: a path that
 * still decodes to something else (`%2e%2e`, `%252e`) is refused, as are
 * `..`, `.`, empty or extra segments, `?`, `#`, a backslash and any folder
 * outside `podcasts/`.
 */
export function inOwnFolder(path: string, userId: string): boolean {
  let decoded: string;
  try { decoded = decodeURIComponent(path); } catch { return false; }
  if (decoded !== path) return false;
  const parts = path.split('/');
  return parts.length === 3 && parts[0] === 'podcasts' && parts[1]!.toLowerCase() === userId.toLowerCase()
    && parts[2] !== '.' && parts[2] !== '..' && SAFE_FILE.test(parts[2]!);
}

const day = (v: unknown): string | null => {
  if (v === null || v === undefined) return null;
  const d = v instanceof Date ? v : new Date(String(v));
  return Number.isNaN(d.getTime()) ? null : d.toISOString().slice(0, 10);
};

function toRow(raw: Record<string, unknown>): EpisodeRow {
  return {
    id: String(raw.id),
    title: typeof raw.title === 'string' ? raw.title : '',
    generationType: typeof raw.generation_type === 'string' ? raw.generation_type : null,
    episodeNumber: raw.episode_number === null || raw.episode_number === undefined ? null : Number(raw.episode_number),
    durationSeconds: raw.duration_seconds === null || raw.duration_seconds === undefined ? null : Number(raw.duration_seconds),
    createdAt: new Date(raw.created_at as string | Date).toISOString(),
    createdKey: createdKey(raw.created_at),
    coversFrom: day(raw.covers_period_start),
    coversTo: day(raw.covers_period_end),
    hasAudio: audioPathOf(raw) !== null,
  };
}

/** The selected `metadata->timings` when it is the stored shape; anything else (absent, null, malformed) is null, quietly. */
function timingsOf(raw: Record<string, unknown>): Timings | null {
  const parsed = Timings.safeParse(raw.timings);
  return parsed.success ? parsed.data : null;
}

function toDetail(raw: Record<string, unknown>): EpisodeDetailRow {
  return {
    ...toRow(raw),
    script: typeof raw.script === 'string' ? raw.script : '',
    description: typeof raw.description === 'string' && raw.description.trim() ? raw.description.trim() : null,
    timings: timingsOf(raw),
  };
}

const QUIET_WINDOW_MS = 7 * 86_400_000;

/** A signer for the podcast bucket from the client the store already has; none when it has no storage. */
function podcastSigner(db: PodcastDbClient): SignAudio {
  const storage = (db as Partial<SigningClient>).storage;
  if (storage && typeof storage.from === 'function') return supabaseSignAudio({ storage }, undefined, PODCAST_AUDIO_BUCKET);
  return () => {
    console.warn('[podcasts] audio link not signed (no storage)');
    return Promise.resolve(null);
  };
}

/** `signAudio` defaults to signing in `podcast-audio` with `db`'s own storage (supabase-js); tests pass their own. */
export function supabasePodcastStore(db: PodcastDbClient, opts: { signAudio?: SignAudio; log?: (line: string) => void } = {}): PodcastStore {
  const sign = opts.signAudio ?? podcastSigner(db);
  const log = opts.log ?? ((line: string) => console.warn(line));
  return {
    async firstEpisode(userId, nowMs) {
      // B7: the four reads below do not depend on each other, so they go out together (one wait, not four).
      // They are still judged in the old order, so who gets `none` and which failure is reported are unchanged.
      // BR.quiet: kind first_episode_try; quiet models quiet_week and nothing_safe_to_say.
      const marks = () => db.from('spend_ledger').select('at').eq('user_id', userId).eq('kind', 'first_episode_try');
      const [firstUser, ready, quietWeek, nothingSafe] = await Promise.all([
        db.from('users').select('access').eq('id', userId).maybeSingle(),
        db.from('podcast_episodes').select('id').eq('user_id', userId).eq('status', 'ready').limit(1),
        marks().eq('model', 'quiet_week').order('at', { ascending: false }).limit(1),
        marks().eq('model', 'nothing_safe_to_say').order('at', { ascending: false }).limit(1),
      ]);
      let user = firstUser;
      // Legacy databases without access treat existing users as members, like null access.
      if (user.error?.code === '42703' || user.error?.code === 'PGRST204') {
        user = await db.from('users').select('id').eq('id', userId).maybeSingle();
      }
      if (user.error) throw new Error(`podcasts access failed (${user.error.code ?? 'unknown'})`);
      if (!user.data) return { state: 'none' };
      const access = (user.data as Record<string, unknown>).access ?? 'member';
      if (access !== 'member' && access !== 'staff') return { state: 'none' };

      if (ready.error) throw new Error(`podcasts ready failed (${ready.error.code ?? 'unknown'})`);
      if ((ready.data as unknown[]).length) return { state: 'none' };

      for (const r of [quietWeek, nothingSafe]) {
        if (r.error) throw new Error(`podcasts first episode failed (${r.error.code ?? 'unknown'})`);
      }
      const times = (data: unknown) => (data as Array<{ at: string | Date }>).map((r) => new Date(r.at).getTime());
      const newestQuiet = Math.max(...times(quietWeek.data), ...times(nothingSafe.data));
      // One read answers both questions that follow: the newest row is the latest arrival, and the batch's
      // types say whether there is any material. (It was two reads of the same rows.)
      // An all-skipped completion stores no profile and ingests nothing, leaving only onboarding_answer rows:
      // no material, so nothing is being made. Any other raw_content (profile, journal, ...) is material.
      // The filter has no neq: read a bounded batch of types (answers are one row per question, far under the cap).
      const material = await db.from('raw_content').select('content_type,created_at').eq('user_id', userId).order('created_at', { ascending: false }).limit(200);
      if (material.error) throw new Error(`podcasts material failed (${material.error.code ?? 'unknown'})`);
      const rows = material.data as Array<{ content_type: string; created_at: string | Date }>;
      if (Number.isFinite(newestQuiet) && (!rows.length || new Date(rows[0]!.created_at).getTime() <= newestQuiet)) {
        // Contract 03 §2: quietWeek shows for 7 days (exactly 7 still shows). Older with nothing newer:
        // the brain will not try again and nothing is being made, so none (never making).
        return nowMs - newestQuiet <= QUIET_WINDOW_MS ? { state: 'quiet' } : { state: 'none' };
      }
      if (!rows.some((r) => r.content_type !== 'onboarding_answer')) return { state: 'none' };
      // Ledger and trace retry counts both leave the state making, so neither needs reading.
      return { state: 'making' };
    },
    async library(userId, before, limit) {
      const base = () => db.from('podcast_episodes').select(EPISODE_COLUMNS).eq('user_id', userId).eq('status', 'ready');
      const rows = await pageBeforeCreated(base, before, limit, 'podcasts library');
      return rows.map(toRow);
    },
    async episode(userId, id, nowMs) {
      // The owner filter is the only guard (the service role skips RLS): never drop it.
      const r = await db.from('podcast_episodes').select(EPISODE_DETAIL_COLUMNS).eq('user_id', userId).eq('id', id).eq('status', 'ready').maybeSingle();
      if (r.error) throw new Error(`podcasts episode failed (${r.error.code ?? 'unknown'})`);
      if (!r.data) return null;
      const raw = r.data as Record<string, unknown>;
      const row = toDetail(raw);
      const path = audioPathOf(raw);
      const without = (noAudio: NoAudioReason): EpisodeFound => {
        log(noAudioLogLine(noAudio));
        return { row, audio: null, noAudio };
      };
      if (!path) return without('no_file');
      if (!inOwnFolder(path, userId)) return without('path_refused');
      const audio = await sign(path, nowMs);
      return audio ? { row, audio } : without('not_signed');
    },
  };
}
