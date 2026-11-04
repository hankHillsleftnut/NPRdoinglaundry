import type { Request, RequestHandler, Response } from 'express';
import { forgetPortrait } from '../you/portrait-cache.js';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** What `DELETE /content/:id` needs from outside, passed in so the route is tested without an agent (routes/content.ts wires the real one). */
export interface DeleteDeps {
  /** The brain's forget for one entry of this person (POST /users/:userId/entries/:id/forget). Throws when the brain did not finish. */
  forget(userId: string, rawContentId: string): Promise<unknown>;
  /** Writes the delete's tombstone (migration 034) before the forget, so a late replay of a v2 entry's send cannot bring it back. Writes nothing for an id that is not this person's sent entry. */
  tombstone(userId: string, rawContentId: string): Promise<unknown>;
}

/**
 * The old app's delete (BE1.5b). It used to delete the raw_content row directly, which left
 * what the brain learned from it (claims, turns, goal reads) and never moved the goal-forget
 * epoch. It now hands the id to the brain's forget, which deletes the row last in one
 * transaction (forget_entry), so the old and new doors forget the same way. A brain that
 * cannot be reached or did not finish is a 500: nothing was deleted, and the retry finishes.
 */
export function deleteContentHandler(deps: DeleteDeps): RequestHandler {
  return async (req: Request, res: Response) => {
    const user = req.user;
    if (!user) {
      res.status(401).json({ success: false, error: 'Unauthorized' });
      return;
    }
    const id = req.params.id;
    if (typeof id !== 'string' || !UUID.test(id)) {
      res.status(400).json({ success: false, error: 'Invalid content id' });
      return;
    }
    try {
      try {
        await deps.tombstone(user.id, id.toLowerCase());
        await deps.forget(user.id, id.toLowerCase());
      } finally {
        // The brain may have finished even when this call failed or timed out: drop the cached portrait either way.
        forgetPortrait(user.id);
      }
      res.json({ success: true, message: 'Content deleted' });
    } catch {
      // Never the error text: it can carry the brain's words.
      console.error('Delete content error: the brain did not forget the entry');
      res.status(500).json({ success: false, error: 'Failed to delete content' });
    }
  };
}
