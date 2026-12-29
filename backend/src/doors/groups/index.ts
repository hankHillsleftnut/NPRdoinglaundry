import { imports } from './imports.js';
import { sources } from './sources.js';
import { shares } from './shares.js';
import type { DoorGroup } from './group.js';
import { invites } from './invites.js';
import { briefs } from './briefs.js';
import { entries } from './entries.js';
import { guesses } from './guesses.js';
import { goals } from './goals.js';
import { account } from './account.js';
import { podcasts } from './podcasts.js';
import { onboarding } from './onboarding.js';
import { corrections } from './corrections.js';
import { you } from './you.js';
import { devices } from './devices.js';
import { conversation } from './conversation.js';
import { threads } from './threads.js';
import { notifications } from './notifications.js';
import { voice } from './voice.js';
import { feedback } from './feedback.js';
import { usage } from './usage.js';
import { PLANNED_ROUTES } from './planned.js';

/**
 * The one ordered list of door groups (P.split.server). router.ts mounts them
 * in this order, after its own `ping` and `diagnostics` and before the 404
 * tail; Express matches in order, so the order is part of the contract. A new
 * group is one line here, add-only.
 */
export const groups: readonly DoorGroup[] = [invites, briefs, entries, guesses, account, podcasts, onboarding, corrections, you, sources, conversation, imports, devices, shares, goals, threads, notifications, voice, usage, feedback];

/** The router's own reportable door (DG.1); `ping` is the kit's sample and not a template the app names. */
export const ROUTER_ROUTES: readonly string[] = ['/v2/diagnostics'];

/**
 * Every `/v2` template the app can name: the router's own, every group's and
 * the planned ones, sorted, each exactly once. diagnostics/ids.ts publishes it
 * as `V2_ROUTE_TEMPLATES`; P.gen-ids reads it for the fixture and the app.
 */
export function allRouteTemplates(): string[] {
  const all = [...ROUTER_ROUTES, ...groups.flatMap((g) => [...g.routes]), ...PLANNED_ROUTES];
  const seen = new Set<string>();
  for (const route of all) {
    if (seen.has(route)) throw new Error(`doors/groups: ${route} is listed twice`);
    seen.add(route);
  }
  return [...seen].sort();
}
