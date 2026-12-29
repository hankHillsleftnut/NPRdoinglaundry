import type { Router } from 'express';
import { z } from 'zod';
import type { DoorFactory } from '../doors/door.js';
import { DoorError } from '../doors/errors.js';
import { DIAGNOSTIC_SCREENS } from '../diagnostics/lists.js';
import type { FeedbackStore } from './store.js';

/**
 * `POST /v2/feedback` (contract 00 §5c): a line to us, "what's going on?".
 * The words are written for us on purpose. They are stored, and never logged:
 * the door log gets the door, the person and the status, as for every door.
 */
export interface FeedbackDoorDeps {
  store: FeedbackStore;
}

export const FeedbackBody = z.object({
  /** Made on the phone, so a retry is the same message. */
  id: z.string().uuid().toLowerCase(),
  words: z.string().trim().min(1).max(1000),
  about: z.enum(['problem', 'idea', 'love']).optional(),
  screen: z.enum(DIAGNOSTIC_SCREENS).optional(),
}).strict();

export function mountFeedbackDoors(router: Router, door: DoorFactory, deps: FeedbackDoorDeps): void {
  router.post('/feedback', door({
    name: 'feedback.create',
    bucket: 'write',
    // Someone stuck at the invite page is exactly who we want to hear from.
    openToWaitlisted: true,
    request: FeedbackBody,
    call: async (ctx, req) => {
      const outcome = await deps.store.keep(ctx.userId, {
        id: req.id, words: req.words, about: req.about ?? null, screen: req.screen ?? null, appVersion: ctx.appVersion,
      });
      if (outcome === 'taken') throw new DoorError('idempotency_mismatch');
      return {};
    },
    map: () => ({}),
  }));
}
