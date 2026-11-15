import type { Router } from 'express';
import { z } from 'zod';
import type { DoorFactory } from '../doors/door.js';
import { DoorError } from '../doors/errors.js';
import type { BriefRow, BriefStore, CreatedBefore } from '../briefs/store.js';
import { hasReadyAudio } from '../briefs/map.js';
import type { EpisodeRow, FirstEpisode, PodcastStore } from './store.js';
import { beforeFor, compare, decodeCursor, libraryResponse, mergePage, pickLead } from './map.js';
import { episodeResponse } from './episode-map.js';
import { FeedbackRequest, feedbackHash, toFeedback, type FeedbackStore } from './feedback.js';

/**
 * The podcasts tab (BE3.x.lib; contract 03 §2, Paper PC-1):
 *   GET /v2/podcasts?cursor=&limit=   { hero, lead, upcoming, items, nextCursor }
 * Reads `podcast_episodes` and `daily_briefs` from the shared database; the
 * brain is never called, so the tab keeps working when the brain is down.
 * The log line carries counts only (items listed, unknown episode kinds),
 * never a title, an excerpt or the cursor.
 *
 * One episode (BE3.x.ep; contract 03 §3, Paper PC-2):
 *   GET /v2/episodes/:id   { episode }   legacy shape: lines from the script, audio signed for 1 h
 * Only the caller's own `ready` episode; anything else (another person's id,
 * a missing id, a row still being made or failed) is `not_found`, so an id
 * never tells whether it exists. The log carries the line count, never a word,
 * and `failures: 1` when the row has an audio file that no link could be made for.
 *
 * Feedback on an episode (BE.episode-feedback; contract 03 §5):
 *   POST /v2/episodes/:id/feedback   { feedback: { id, verdict, createdAt } }
 * Written straight into `episode_feedback` by one SQL function (migration 032),
 * once per clientFeedbackId: 201 new, 200 replay, 409 a different body. The log
 * carries `events: 1`, never the text.
 */
export interface PodcastDoorDeps {
  podcasts: PodcastStore;
  briefs: Pick<BriefStore, 'listBeforeCreated'>;
  /** Thumbs and a note (BE.episode-feedback); a missing store fails closed. */
  feedback?: FeedbackStore;
}

const LibraryQuery = z.object({
  cursor: z.string().min(1).max(300).optional(),
  limit: z.coerce.number().int().min(1).max(50).optional(),
}).strict();

const EpisodeById = z.object({ id: z.string().uuid() }).strict();

export const LIBRARY_DEFAULT_LIMIT = 20;
/** How many briefs one look for the lead reads (a voiced one; those without audio yet are skipped). */
export const LEAD_WINDOW = 20;
/** How many looks of LEAD_WINDOW the lead's search takes at most; past that the door logs `dropped: 1`. */
export const LEAD_SCAN_PAGES = 10;

type CreatedBrief = BriefRow & { createdKey: string };

/**
 * The newest voiced brief that could lead, read newest first LEAD_WINDOW at a time, so silent or still-making
 * briefs piled above it never hide it. The search stops at the first voiced brief, at the end of the briefs,
 * once it is past the hero (an older brief can't lead), or after LEAD_SCAN_PAGES looks (`exhausted`).
 */
export async function findLeadBrief(
  briefs: Pick<BriefStore, 'listBeforeCreated'>, userId: string, hero: EpisodeRow | null,
): Promise<{ brief: CreatedBrief | null; exhausted: boolean }> {
  let before: CreatedBefore | null = null;
  for (let look = 0; look < LEAD_SCAN_PAGES; look++) {
    const rows = await briefs.listBeforeCreated(userId, before, LEAD_WINDOW);
    const voiced = rows.find(hasReadyAudio);
    if (voiced) return { brief: voiced, exhausted: false };
    const last = rows[rows.length - 1];
    if (!last || rows.length < LEAD_WINDOW) return { brief: null, exhausted: false };
    const heroFirst = hero && compare({ at: hero.createdKey, kind: 'episode', id: hero.id }, { at: last.createdKey, kind: 'brief', id: last.id }) <= 0;
    if (heroFirst) return { brief: null, exhausted: false };
    before = { at: last.createdKey, tie: { below: last.id } };
  }
  return { brief: null, exhausted: true };
}

export function mountPodcastDoors(router: Router, door: DoorFactory, deps: PodcastDoorDeps): void {
  router.get('/podcasts', door({
    name: 'podcasts.library',
    bucket: 'read',
    request: LibraryQuery,
    call: async (ctx, q) => {
      const cursor = q.cursor === undefined ? null : decodeCursor(q.cursor);
      if (q.cursor !== undefined && cursor === null) throw new DoorError('invalid_request');
      const limit = q.limit ?? LIBRARY_DEFAULT_LIMIT;
      // One more than a page from each source tells whether anything is left; one more
      // again because the lead is taken out of the list.
      const [episodes, briefs] = await Promise.all([
        deps.podcasts.library(ctx.userId, cursor ? beforeFor('episode', cursor) : null, limit + 2),
        deps.briefs.listBeforeCreated(ctx.userId, cursor ? beforeFor('brief', cursor) : null, limit + 2),
      ]);
      // The hero is the newest ready episode: the first row of a first page, else asked for. It stays what it
      // was (onboarding and `upcoming` key off it; older builds draw it). The lead (Founder, 5 Nov) is the
      // newest ready item of either kind, on the first page only, and is the one item taken out of the list.
      // Every page needs the lead to leave it out of the list, so it is searched for from the newest briefs, never the page.
      const hero = cursor === null ? (episodes[0] ?? null) : ((await deps.podcasts.library(ctx.userId, null, 1))[0] ?? null);
      const search = await findLeadBrief(deps.briefs, ctx.userId, hero);
      const lead = pickLead(hero, search.brief ? [search.brief] : []);
      const { page, nextCursor } = mergePage(
        episodes.filter((e) => !(lead?.kind === 'episode' && e.id === lead.row.id)),
        briefs.filter((b) => !(lead?.kind === 'brief' && b.id === lead.row.id)),
        limit,
      );
      let upcoming: FirstEpisode | undefined;
      let firstEpisodeFailures = 0;
      if (cursor === null && hero === null) {
        try {
          upcoming = await deps.podcasts.firstEpisode?.(ctx.userId, ctx.now);
        } catch {
          upcoming = { state: 'none' };
          firstEpisodeFailures = 1;
        }
      }
      return {
        ...libraryResponse(cursor === null ? hero : null, page, nextCursor, cursor === null, upcoming, cursor === null ? lead : null),
        firstEpisodeFailures,
        leadSearchExhausted: search.exhausted,
      };
    },
    map: (r) => r.library,
    logCounts: (r) => ({
      events: r.library.items.length + (r.library.lead || r.library.hero ? 1 : 0),
      ...(r.unknownKinds ? { nulledFields: r.unknownKinds } : {}),
      ...(r.firstEpisodeFailures ? { failures: r.firstEpisodeFailures } : {}),
      // the lead's search gave up before finding a voiced brief: one may still sit under earlier
      ...(r.leadSearchExhausted ? { dropped: 1 } : {}),
    }),
  }));

  router.get('/episodes/:id', door({
    name: 'episodes.get',
    bucket: 'read',
    request: EpisodeById,
    call: async (ctx, req) => {
      // A store without the method fails closed (`internal`, reported), never a quiet 404.
      if (!deps.podcasts.episode) throw new Error('episodes are not configured');
      const found = await deps.podcasts.episode(ctx.userId, req.id, ctx.now);
      if (!found) throw new DoorError('not_found');
      return episodeResponse(found.row, found.audio, found.noAudio);
    },
    map: (r) => ({ episode: r.episode }),
    logCounts: (r) => ({
      events: r.episode.lines.length,
      ...(r.unknown ? { nulledFields: 1 } : {}),
      // the row has an audio file and no link could be made for it (the store's line says which way)
      ...(r.audioFailed ? { failures: 1 } : {}),
    }),
  }));

  router.post('/episodes/:id/feedback', door({
    name: 'episodes.feedback',
    bucket: 'write',
    request: FeedbackRequest,
    call: async (ctx, req) => {
      if (!deps.feedback) throw new Error('episode feedback is not configured');
      const clientFeedbackId = req.clientFeedbackId.toLowerCase();
      if (ctx.idempotencyKey?.toLowerCase() !== clientFeedbackId) throw new DoorError('invalid_request');
      const verdict = req.verdict ?? null;
      const text = req.text ?? null;
      const r = await deps.feedback.give({
        userId: ctx.userId, episodeId: req.id.toLowerCase(), clientFeedbackId, verdict, text, given: req.given,
        requestHash: feedbackHash(req.id, verdict, text, req.given),
      });
      if (r.outcome === 'not_found') throw new DoorError('not_found');
      if (r.outcome === 'mismatch') throw new DoorError('idempotency_mismatch');
      return { created: r.outcome === 'created', feedback: r.feedback };
    },
    map: (r) => toFeedback(r.feedback),
    status: (r) => (r.created ? 201 : 200),
    logCounts: () => ({ events: 1 }),
  }));
}
