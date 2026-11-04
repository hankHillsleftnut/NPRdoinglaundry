import { createHash } from 'node:crypto';
import { z } from 'zod';
import type { AccessRpcClient } from '../access/store.js';

/**
 * Thumbs and a note on an episode (BE.episode-feedback; contract 03 §5).
 * One SQL function (`give_episode_feedback`, migration 032) does the owner
 * check, the idempotency and the insert in one transaction. The text is
 * never logged and never part of an error.
 */

/** Trimmed, 1-2000 UTF-16 units (what the app counts). */
const Text = z.string().trim().min(1).max(2000);

const FeedbackShape = z.object({
  clientFeedbackId: z.string().uuid(),
  verdict: z.enum(['more', 'less']).optional(),
  text: Text.optional(),
  given: z.enum(['tap', 'typed', 'voice']),
});

/** The body plus the path's id, strict as one object (the door merges path and body); at least one of verdict and text. */
export const FeedbackRequest = FeedbackShape.extend({ id: z.string().uuid() }).strict()
  .refine((b) => b.verdict !== undefined || b.text !== undefined, { message: 'verdict or text' });

export const FeedbackOut = z.object({
  feedback: z.object({ id: z.string().uuid(), verdict: z.enum(['more', 'less']).nullable(), createdAt: z.string() }),
});
export type FeedbackOut = z.infer<typeof FeedbackOut>;

export interface StoredFeedback {
  id: string;
  verdict: 'more' | 'less' | null;
  createdAt: string;
}

export type GiveOutcome =
  | { outcome: 'created' | 'replayed'; feedback: StoredFeedback }
  | { outcome: 'mismatch' }
  | { outcome: 'not_found' };

export interface FeedbackStore {
  give(args: {
    userId: string; episodeId: string; clientFeedbackId: string; verdict: 'more' | 'less' | null;
    text: string | null; given: 'tap' | 'typed' | 'voice'; requestHash: string;
  }): Promise<GiveOutcome>;
}

/** What the retry must repeat: the episode, the verdict, the words and how they were given (never the key). */
export function feedbackHash(episodeId: string, verdict: string | null, text: string | null, given: string): string {
  return createHash('sha256').update(JSON.stringify([episodeId.toLowerCase(), verdict, text, given])).digest('hex');
}

export function toFeedback(f: StoredFeedback): FeedbackOut {
  return { feedback: { id: f.id, verdict: f.verdict, createdAt: f.createdAt } };
}

export function supabaseFeedbackStore(db: AccessRpcClient): FeedbackStore {
  return {
    async give(a) {
      const { data, error } = await db.rpc('give_episode_feedback', {
        p_user: a.userId, p_episode: a.episodeId, p_client_feedback_id: a.clientFeedbackId,
        p_verdict: a.verdict, p_text: a.text, p_given: a.given, p_request_hash: a.requestHash,
      });
      // The database code only: an error message can carry row values.
      if (error) throw new Error(`give_episode_feedback: ${(error as { code?: string }).code ?? 'unknown'}`);
      const raw = data as Record<string, unknown> | null;
      if (raw?.outcome === 'mismatch') return { outcome: 'mismatch' };
      if (raw?.outcome === 'not_found') return { outcome: 'not_found' };
      if ((raw?.outcome === 'created' || raw?.outcome === 'replayed') && typeof raw.id === 'string' && typeof raw.created_at === 'string') {
        const verdict = raw.verdict === 'more' || raw.verdict === 'less' ? raw.verdict : null;
        return { outcome: raw.outcome, feedback: { id: raw.id, verdict, createdAt: new Date(raw.created_at).toISOString() } };
      }
      throw new Error('give_episode_feedback: malformed answer');
    },
  };
}
