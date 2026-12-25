import { insertRawContent, type InsertClient, type InsertOutcome } from '../services/content-insert.js';
import type { DedupInput } from '../services/dedup-key.js';
import { ACCESS_STATES, type AccessState } from '../access/store.js';
import { ACCEPTED_QUESTION_KEYS, GIVEN, answerFingerprint, type ChatAnswer, type Given, type ProfileAnswer, type QuestionKey } from './profile.js';

/**
 * First run's answers and the onboarding-complete step in the shared database
 * (BE2.2b.min). Every read and write names the caller (`user_id = $user`), so
 * one person's answers can never reach another's profile.
 *
 * - An answer is one `raw_content` row (`onboarding_answer`), stored once per
 *   clientEntryId through insertRawContent's explicit key. It is stored
 *   `completed` and never handed to ingest: the brain reads the person's words
 *   through the composed profile, and a `pending` row would hold the
 *   onboarding pipeline in "reading" (agent loadOnboardingFacts counts
 *   pending/processing only).
 * - The profile is one `onboarding_profile` row per composition (explicit key
 *   from profile.ts's profileKey), left `pending` for ingest. Storing a newer
 *   profile marks the person's older pending profile rows `completed`: only
 *   the newest is ever handed to ingest, and the brain counts a pending row as
 *   unread (agent src/onboarding/pipeline.ts loadOnboardingFacts), so a row
 *   left pending would hold their first episode to the 20-minute timeout.
 *   `completed` is the one value of raw_content's CHECK (pending, processing,
 *   completed, failed) that the brain neither waits on nor leases; its readers
 *   of the profile (first pass, the episode) pick the newest row by created_at
 *   and never look at the status.
 * - complete is one guarded UPDATE: only `approved` becomes `member`.
 *
 * Errors carry no row values: a database message can quote the words.
 */

export const ANSWER_TYPE = 'onboarding_answer';
/** What the brain marks its rows with when it keeps an answer from the onboarding chat (agent src/story/next-question.ts keepAnswer). */
export const CHAT_SOURCE = 'onboarding_chat';
export const PROFILE_TYPE = 'onboarding_profile';
/** How many of a person's answer rows the profile reads (newest first); 13 keys answered a few times each fit well under it. */
export const ANSWER_READ_LIMIT = 500;

export interface StoredAnswer extends ProfileAnswer {
  /** The person's moment (content_date), ISO 8601 UTC with ms. */
  createdAt: string;
}

export type SaveAnswerOutcome =
  | { outcome: 'created' | 'replayed'; answer: StoredAnswer }
  | { outcome: 'mismatch' };

export interface OnboardingStore {
  /** Stores one answer once per (person, clientEntryId); the same key with another body is a mismatch. */
  saveAnswer(input: {
    userId: string; clientEntryId: string; questionKey: QuestionKey; given: Given; text: string; createdAtIso: string; appVersion: string | null;
  }): Promise<SaveAnswerOutcome>;
  /** The caller's latest answer per key (by their moment, then arrival), in no particular order. */
  latestAnswers(userId: string): Promise<StoredAnswer[]>;
  /**
   * The caller's latest answer per question from the onboarding chat, where the brain chose the question
   * (next-turn.ts) and stored the answer itself. The profile needs them too: `complete` hands the newest profile
   * to the brain's first read, and one built from the fixed questions alone would leave the whole chat out.
   */
  chatAnswers(userId: string): Promise<ChatAnswer[]>;
  /**
   * Stores one composed profile once per key; `created` false when it was already there.
   * `createdAtIso` stamps the row (the newest arrival among its answers), so the
   * brain's "newest profile" is the one that saw the most, whatever order two
   * concurrent writes land in. The person's older pending profile rows (by
   * that stamp) are marked `completed`, so only the newest stays for ingest.
   */
  saveProfile(input: { userId: string; text: string; key: string; answers: number; createdAtIso: string; nowIso: string }): Promise<{ id: string; created: boolean }>;
  /**
   * Marks every pending profile row of the person `completed`: the person's
   * words were taken back (every latest answer is now skipped), so there is no
   * profile to compose and nothing the brain should wait on.
   */
  retireProfiles(userId: string, nowIso: string): Promise<void>;
  /**
   * approved -> member (guarded); any other state unchanged. The state now, or
   * null when there is no such person. `moved` is true only for the call whose
   * guarded UPDATE matched: the one that ended this person's first run.
   */
  complete(userId: string): Promise<{ state: AccessState; moved: boolean } | null>;
}

/** The supabase-js builder slice the store uses (tests answer it from PGlite: tests/support/pglite-onboarding.ts). */
export interface OnboardingQueryResult { data: unknown; error: { code?: string } | null }
export interface OnboardingFilter extends PromiseLike<OnboardingQueryResult> {
  eq(column: string, value: unknown): OnboardingFilter;
  order(column: string, opts: { ascending: boolean }): OnboardingFilter;
  limit(n: number): OnboardingFilter;
  maybeSingle(): PromiseLike<OnboardingQueryResult>;
}
export interface OnboardingUpdate extends PromiseLike<OnboardingQueryResult> {
  eq(column: string, value: unknown): OnboardingUpdate;
  lt(column: string, value: unknown): OnboardingUpdate;
  select(columns: string): { maybeSingle(): PromiseLike<OnboardingQueryResult> };
}
export interface OnboardingDbClient {
  from(table: string): {
    insert(row: Record<string, unknown>): { select(columns: string): { single(): PromiseLike<{ data: { id: string } | null; error: { code?: string; message: string } | null }> } };
    select(columns: string): OnboardingFilter;
    update(values: Record<string, unknown>): OnboardingUpdate;
  };
}

const TABLE = 'raw_content';
const ANSWER_COLUMNS = 'id,content,metadata,content_date,created_at';

function failed(what: string, r: { error: { code?: string } | null }): never {
  throw new Error(`${what} failed (${r.error?.code ?? 'unknown'})`);
}

const iso = (v: unknown): string => new Date(v as string | Date).toISOString();
const record = (v: unknown): Record<string, unknown> => (v && typeof v === 'object' && !Array.isArray(v) ? v as Record<string, unknown> : {});
const isKey = (v: unknown): v is QuestionKey => typeof v === 'string' && (ACCEPTED_QUESTION_KEYS as readonly string[]).includes(v);
const isGiven = (v: unknown): v is Given => typeof v === 'string' && (GIVEN as readonly string[]).includes(v);

/** A stored answer row and when it arrived, or null when it isn't one this door wrote (a row without a known key). */
function toAnswer(raw: Record<string, unknown>): { answer: StoredAnswer; arrivedAt: string } | null {
  const meta = record(raw.metadata);
  if (!isKey(meta.questionKey) || !isGiven(meta.given) || typeof raw.content !== 'string') return null;
  const createdAt = iso(raw.content_date ?? raw.created_at);
  return {
    answer: { id: String(raw.id), questionKey: meta.questionKey, given: meta.given, text: raw.content, createdAt },
    arrivedAt: raw.created_at ? iso(raw.created_at) : createdAt,
  };
}

/** A row the brain kept from the onboarding chat, or null when it isn't one. The question is one line in the profile. */
function toChatAnswer(raw: Record<string, unknown>): { key: string; answer: ChatAnswer } | null {
  const meta = record(raw.metadata);
  if (meta.source !== CHAT_SOURCE || typeof meta.questionKey !== 'string' || isKey(meta.questionKey)) return null;
  if (typeof meta.question !== 'string' || typeof raw.content !== 'string' || raw.content.trim() === '') return null;
  const question = meta.question.replace(/\s+/g, ' ').trim();
  if (question === '') return null;
  return { key: meta.questionKey, answer: { id: String(raw.id), question, text: raw.content, arrivedAt: iso(raw.created_at) } };
}

/** insertRawContent, with any error's words left behind (a Postgres message can quote the row). */
async function insertOnce(db: OnboardingDbClient, what: string, row: Record<string, unknown> & { user_id: string }, dedup: DedupInput): Promise<InsertOutcome> {
  try {
    // The cast is confined to this boundary, as in routes/content.ts.
    return await insertRawContent(db as unknown as InsertClient, TABLE, row, dedup);
  } catch {
    throw new Error(`${what} insert failed`);
  }
}

export function supabaseOnboardingStore(db: OnboardingDbClient): OnboardingStore {
  return {
    async saveAnswer({ userId, clientEntryId, questionKey, given, text, createdAtIso, appVersion }) {
      const outcome = await insertOnce(db, 'onboarding answer', {
        user_id: userId,
        content_type: ANSWER_TYPE,
        content: text,
        content_date: createdAtIso,
        metadata: { questionKey, given, client_entry_id: clientEntryId, ...(appVersion ? { app_version: appVersion } : {}) },
        authorship: 'self',
        // Read through the profile, never on its own: not pending, so the brain neither ingests it nor waits on it.
        processing_status: 'completed',
      }, {
        userId, contentType: ANSWER_TYPE, content: answerFingerprint({ questionKey, given, text }), idempotencyKey: clientEntryId,
      });
      if (outcome.kind === 'key_reused') return { outcome: 'mismatch' };
      if (outcome.kind === 'inserted') {
        return { outcome: 'created', answer: { id: outcome.id, questionKey, given, text, createdAt: iso(createdAtIso) } };
      }
      const r = await db.from(TABLE).select(ANSWER_COLUMNS).eq('user_id', userId).eq('id', outcome.id).maybeSingle();
      if (r.error) failed('onboarding answer replay', r);
      const stored = r.data ? toAnswer(r.data as Record<string, unknown>) : null;
      if (!stored) throw new Error('onboarding answer replay: stored row unreadable');
      return { outcome: 'replayed', answer: stored.answer };
    },

    async latestAnswers(userId) {
      const r = await db.from(TABLE).select(ANSWER_COLUMNS).eq('user_id', userId).eq('content_type', ANSWER_TYPE)
        .order('created_at', { ascending: false }).limit(ANSWER_READ_LIMIT);
      if (r.error) failed('onboarding answers', r);
      const latest = new Map<QuestionKey, { answer: StoredAnswer; arrivedAt: string }>();
      for (const raw of (Array.isArray(r.data) ? r.data : []) as Record<string, unknown>[]) {
        const a = toAnswer(raw);
        if (!a) continue;
        const held = latest.get(a.answer.questionKey);
        const newer = !held || a.answer.createdAt > held.answer.createdAt || (a.answer.createdAt === held.answer.createdAt && a.arrivedAt > held.arrivedAt);
        if (newer) latest.set(a.answer.questionKey, a);
      }
      return [...latest.values()].map((a) => ({ ...a.answer, arrivedAt: a.arrivedAt }));
    },

    async chatAnswers(userId) {
      const r = await db.from(TABLE).select(ANSWER_COLUMNS).eq('user_id', userId).eq('content_type', ANSWER_TYPE)
        .order('created_at', { ascending: false }).limit(ANSWER_READ_LIMIT);
      if (r.error) failed('onboarding chat answers', r);
      const latest = new Map<string, ChatAnswer>();
      for (const raw of (Array.isArray(r.data) ? r.data : []) as Record<string, unknown>[]) {
        const a = toChatAnswer(raw);
        // newest first, so the first one seen for a question is the latest
        if (a && !latest.has(a.key)) latest.set(a.key, a.answer);
      }
      return [...latest.values()];
    },

    async saveProfile({ userId, text, key, answers, createdAtIso, nowIso }) {
      const outcome = await insertOnce(db, 'onboarding profile', {
        user_id: userId,
        content_type: PROFILE_TYPE,
        content: text,
        content_date: nowIso,
        created_at: createdAtIso,
        metadata: { source: 'v2.onboarding.answers', answers },
        authorship: 'self',
      }, { userId, contentType: PROFILE_TYPE, content: text, idempotencyKey: `profile:${key}` });
      // Older compositions are done with: the brain must not wait on them.
      // Everything pending that is strictly older (by stamp) than the newest
      // pending row is marked, whichever order two writes land in: when the
      // older composition lands last, it is the one marked, not left beside
      // the newer. Strictly older, so the newest is never marked itself. A
      // replay runs it too: a crash between the insert and this is caught up
      // on the retry.
      const newest = await db.from(TABLE).select('created_at')
        .eq('user_id', userId).eq('content_type', PROFILE_TYPE).eq('processing_status', 'pending')
        .order('created_at', { ascending: false }).limit(1).maybeSingle();
      if (newest.error) failed('onboarding profile newest', newest);
      const keep = newest.data ? iso(record(newest.data).created_at) : createdAtIso;
      const superseded = await db.from(TABLE)
        .update({ processing_status: 'completed', processed_at: nowIso })
        .eq('user_id', userId).eq('content_type', PROFILE_TYPE).eq('processing_status', 'pending').lt('created_at', keep);
      if (superseded.error) failed('onboarding profile supersede', superseded);
      return { id: outcome.id, created: outcome.kind === 'inserted' };
    },

    async retireProfiles(userId, nowIso) {
      const retired = await db.from(TABLE)
        .update({ processing_status: 'completed', processed_at: nowIso })
        .eq('user_id', userId).eq('content_type', PROFILE_TYPE).eq('processing_status', 'pending');
      if (retired.error) failed('onboarding profile retire', retired);
    },

    async complete(userId) {
      const moved = await db.from('users').update({ access: 'member' }).eq('id', userId).eq('access', 'approved').select('access').maybeSingle();
      if (moved.error) failed('onboarding complete', moved);
      if (moved.data) return { state: 'member', moved: true };
      const now = await db.from('users').select('access').eq('id', userId).maybeSingle();
      if (now.error) failed('onboarding complete read', now);
      if (now.data === null || now.data === undefined) return null;
      const state = record(now.data).access;
      if (typeof state !== 'string' || !(ACCESS_STATES as readonly string[]).includes(state)) throw new Error('onboarding complete: unknown access state');
      return { state: state as AccessState, moved: false };
    },
  };
}
