import { z } from 'zod';
import { DIAGNOSTIC_CONTROLS, DIAGNOSTIC_SCREENS, DIAGNOSTIC_SHEETS } from './lists.js';

/** UTC with a Z, e.g. 2026-10-22T09:30:00.000Z; an offset is refused. */
const at = z.string().datetime();
const ms = z.number().int().min(0).max(24 * 60 * 60 * 1000);

/** One thing the app did. Also what `POST /v2/events` takes (usage/doors.ts). */
export const AppEvent = z.object({
  t: at,
  kind: z.enum([
    'app_launch', 'app_foreground', 'app_background', 'screen_shown', 'screen_left', 'control_tapped',
    'sheet_opened', 'sheet_closed', 'playback_started', 'playback_paused', 'playback_ended',
    'permission_prompted', 'permission_answered',
  ]),
  screen: z.enum(DIAGNOSTIC_SCREENS).optional(),
  control: z.enum(DIAGNOSTIC_CONTROLS).optional(),
  sheet: z.enum(DIAGNOSTIC_SHEETS).optional(),
  /** A playback item's id (an episode or brief id), never its title. */
  itemId: z.string().uuid().optional(),
  positionMs: ms.optional(),
  permission: z.enum(['microphone', 'notifications', 'health', 'calendar', 'photos', 'contacts', 'speech']).optional(),
  granted: z.boolean().optional(),
}).strict();
