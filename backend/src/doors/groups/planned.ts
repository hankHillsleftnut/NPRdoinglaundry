/**
 * `/v2` templates the app may name in a diagnostics report that no group on
 * this router serves (P.split.server): either a door app.ts mounts outside the
 * router, or a contract route with no door yet. The bite that builds a door
 * moves its template from here into its group's `routes`; the union
 * (groups/index.ts) does not change, so the fixture and the app's ids don't.
 */
export const PLANNED_ROUTES: readonly string[] = [
  // Mounted by app.ts ahead of the router (public, or with their own auth).
  '/v2/auth/apple',
  '/v2/auth/google',
  '/v2/auth/refresh',
  '/v2/auth/signout',
  '/v2/meta',
  // No door yet (DG.ids-00): named in contracts 00-07 with an app caller.
  '/v2/conversation',
  '/v2/conversation/stream',
  '/v2/corrections',
  '/v2/corrections/confirm',
  '/v2/devices',
  '/v2/devices/:token',
  '/v2/entitlement',
  '/v2/entries/:id/took',
  '/v2/episodes/:id/claims/:claimId',
  '/v2/episodes/:id/feedback',
  '/v2/episodes/jobs',
  '/v2/episodes/jobs/:id',
  '/v2/episodes/jobs/first',
  '/v2/goals',
  '/v2/knows-you',
  '/v2/onboarding/goals',
  '/v2/sources',
  '/v2/sources/:id/connect',
];
