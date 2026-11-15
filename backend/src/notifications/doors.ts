import type { Router } from 'express';
import { z } from 'zod';
import type { DoorFactory } from '../doors/door.js';
import { QUIET } from '../push/schedule.js';
import type { NotificationPreferences, NotificationPreferenceStore } from './store.js';

/**
 * Notification preferences (contract 07 §5.4; change 52's off switch):
 *   GET /v2/notifications/preferences
 *   PUT /v2/notifications/preferences   any subset of the four switches
 * Both answer the full set and the quiet hours (read-only in v1). The sender
 * reads the switch when it finds something ready and again just before it
 * sends, so "off" holds for a push already waiting for the morning.
 */
export interface NotificationDoorDeps {
  preferences: NotificationPreferenceStore;
}

export const PreferencesBody = z.object({
  briefReady: z.boolean().optional(),
  episodeReady: z.boolean().optional(),
  questions: z.boolean().optional(),
  checkIns: z.boolean().optional(),
}).strict().refine((b) => Object.values(b).some((v) => v !== undefined));

const Nothing = z.object({}).strict();
const answer = (p: NotificationPreferences) => ({ ...p, quietHours: { start: QUIET.start, end: QUIET.end } });

export function mountNotificationDoors(router: Router, door: DoorFactory, deps: NotificationDoorDeps): void {
  router.get('/notifications/preferences', door({
    name: 'notifications.preferences.get',
    bucket: 'read',
    request: Nothing,
    call: (ctx) => deps.preferences.get(ctx.userId),
    map: answer,
  }));

  router.put('/notifications/preferences', door({
    name: 'notifications.preferences.put',
    bucket: 'write',
    request: PreferencesBody,
    call: (ctx, req) => deps.preferences.set(ctx.userId, req),
    map: answer,
  }));
}
