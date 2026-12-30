import type { Router } from 'express';
import { z } from 'zod';
import type { DoorFactory } from '../doors/door.js';
import { AppEvent } from '../diagnostics/app-event.js';
import type { UsageRow, UsageWriter } from './events.js';

/**
 * `POST /v2/events` (contract 00 §5b): what the app did, a few at a time, so we
 * can see where people start and where they stop.
 *
 * It takes the same events as "send a report" and nothing else: screens, sheets
 * and controls from the closed lists in diagnostics/ids.ts, times, ids and
 * numbers. There is no field that could hold a person's words. The person is
 * the token's, never the body's.
 *
 * At most once: the app forgets a batch when it sends it, so a lost answer
 * loses a few events and never counts them twice.
 */
export interface UsageDoorDeps {
  /** Null when usage events are off (USAGE_EVENTS_ENABLED): the door still answers, and the app stops sending. */
  writer: Pick<UsageWriter, 'record'> | null;
}

export const MAX_APP_EVENTS = 100;
/** The app keeps events 7 days; a phone's clock may run a little fast. */
const OLDEST_MS = 7 * 24 * 60 * 60 * 1000;
const FASTEST_CLOCK_MS = 5 * 60 * 1000;

export const EventsBody = z.object({
  /** One opening of the app, made on the phone. Not the device, not the person. */
  sessionId: z.string().uuid(),
  events: z.array(AppEvent).min(1).max(MAX_APP_EVENTS),
}).strict();

type AppEventInput = z.infer<typeof AppEvent>;

/** The stored name: the screen or control where there is one, so a funnel reads without opening properties. */
export function rowFromAppEvent(event: AppEventInput, who: { userId: string; sessionId: string; appVersion: string | null }): UsageRow {
  const { t, kind, ...rest } = event;
  return {
    user_id: who.userId,
    source: 'app',
    kind: kind === 'screen_shown' ? 'screen' : 'track',
    name: kind,
    properties: Object.fromEntries(Object.entries(rest).filter(([, v]) => v !== undefined)) as UsageRow['properties'],
    app_version: who.appVersion,
    session_id: who.sessionId,
    occurred_at: t,
  };
}

export function mountUsageDoors(router: Router, door: DoorFactory, deps: UsageDoorDeps): void {
  router.post('/events', door({
    name: 'events.create',
    bucket: 'events',
    // The gate and the waitlist are the first places people stop.
    openToWaitlisted: true,
    request: EventsBody,
    call: async (ctx, req) => {
      if (!deps.writer) return { keeping: false, kept: 0, received: req.events.length };
      let kept = 0;
      for (const event of req.events) {
        const at = Date.parse(event.t);
        if (at < ctx.now - OLDEST_MS || at > ctx.now + FASTEST_CLOCK_MS) continue;
        deps.writer.record(rowFromAppEvent(event, { userId: ctx.userId, sessionId: req.sessionId, appVersion: ctx.appVersion }));
        kept += 1;
      }
      return { keeping: true, kept, received: req.events.length };
    },
    map: ({ keeping }) => ({ keeping }),
    logCounts: ({ kept, received }) => ({ events: kept, dropped: received - kept }),
  }));
}
