import type { Router } from 'express';
import { z } from 'zod';
import type { DoorFactory } from '../doors/door.js';
import { DoorError } from '../doors/errors.js';
import { CLOCK_SKEW_MS, Entry, toEntry } from '../entries/doors.js';
import { requestHash } from '../services/content-insert.js';
import type { ShareStore } from './store.js';
import { checkShareUrl } from './url.js';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const words = (max: number) => z.string().trim().max(max).refine((s) => !s.includes('\u0000'));
/** Contract 07 §2.2: a goal accompanies kept/changed, never none. */
export const ShareCreateBody = z.object({
  clientEntryId: z.string().regex(UUID),
  url: words(2048).refine((s) => !s || checkShareUrl(s) !== null).optional(),
  text: words(20_000).optional(),
  note: words(2000).optional(),
  goalId: z.string().regex(UUID).optional(),
  goalChoice: z.enum(['kept', 'changed', 'none']),
  sharedAt: z.string().datetime().refine((s) => !Number.isNaN(Date.parse(s))),
}).strict().refine((b) => Boolean(b.url || b.text) && ((b.goalChoice === 'none') === (b.goalId === undefined)));
export type ShareCreateBody = z.infer<typeof ShareCreateBody>;

const SharedThing = z.object({
  url: z.string(), kind: z.enum(['page', 'video', 'post', 'unknown']), title: z.string().max(200).optional(), site: z.string(),
  length: z.object({ unit: z.enum(['read', 'watch']), minutes: z.number() }).strict().optional(),
}).strict();
export const ShareResponse = z.object({ entry: Entry, thing: SharedThing.nullable() }).strict();

/** The person's reason precedes the thing, for the brain's material capture. */
export function composeContent(body: Pick<ShareCreateBody, 'note' | 'text' | 'url'>): string {
  const note = body.note?.trim();
  return [note && !/[.!?]$/.test(note) ? `${note}.` : note, body.text?.trim(), body.url?.trim()].filter(Boolean).join(' ');
}

export interface ShareDoorDeps {
  shares: ShareStore;
  startIngest: (userId: string, rawContentId: string) => void;
}

export function mountShareDoors(router: Router, door: DoorFactory, deps: ShareDoorDeps): void {
  router.post('/shares', door({
    name: 'shares.create', bucket: 'write', request: ShareCreateBody,
    call: async (ctx, body) => {
      const clientEntryId = body.clientEntryId.toLowerCase();
      if (ctx.idempotencyKey?.toLowerCase() !== clientEntryId) throw new DoorError('invalid_request');
      const sent = Date.parse(body.sharedAt);
      if (sent < ctx.now - 30 * 24 * 60 * 60_000) throw new DoorError('invalid_request');
      const url = body.url ? checkShareUrl(body.url) : null;
      if (body.url && url === null) throw new DoorError('invalid_request');
      if (body.goalId && !(await deps.shares.ownsGoal(ctx.userId, body.goalId))) throw new DoorError('not_found');
      const result = await deps.shares.create({
        userId: ctx.userId, clientEntryId, text: composeContent({ ...body, url: url ?? undefined }),
        contentDateIso: new Date(sent > ctx.now + CLOCK_SKEW_MS ? ctx.now : sent).toISOString(),
        // Hash the validated body before clock clamping or URL normalization, including the goal choice.
        requestHash: requestHash('shared_link', JSON.stringify(body)), appVersion: ctx.appVersion, zone: ctx.timeZone,
        nowIso: new Date(ctx.now).toISOString(),
        extra: { ...(url ? { url } : {}), ...(body.goalId ? { goal_id: body.goalId } : {}), goal_choice: body.goalChoice },
      });
      // The person deleted this entry: the outbox drops the send (a 4xx), nothing is created.
      if (result.outcome === 'deleted') throw new DoorError('not_found');
      if (result.outcome === 'mismatch') throw new DoorError('idempotency_mismatch');
      if (result.outcome === 'no_user') throw new DoorError('unauthenticated');
      if (result.outcome === 'created') deps.startIngest(ctx.userId, result.entry.id);
      return { entry: result.entry, created: result.outcome === 'created' };
    },
    map: (r): z.infer<typeof ShareResponse> => ({ entry: toEntry(r.entry), thing: null }),
    status: (r) => r.created ? 201 : 200,
  }));
}
