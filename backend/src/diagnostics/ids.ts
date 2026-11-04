import { allRouteTemplates } from '../doors/groups/index.js';

/**
 * The closed lists a diagnostics report may name (DG.1). Each one is a list of
 * constants in the app's code, so nothing in a report can be words a person
 * typed or a name they gave something: a slug pattern would still let
 * `/v2/search/divorce-lawyer` or `call_mom` through, a closed list can't.
 *
 * The app records from the same lists: `docs/team/contracts/fixtures/00/
 * diagnostics.ids.json` is this file as JSON, a backend test holds the two
 * equal, and DG.3/DG.4 decode the fixture so the app's enums can't drift.
 * Edit the lists here, then run `npm --prefix backend run gen:ids` to write
 * the fixture and the app's Swift enums, reviewed like any contract change.
 */

/**
 * Every `/v2` route the app can call, as templates (`:param` for every dynamic
 * segment): the routes contracts 00-07 define that have a door or an app
 * caller today. P.split.server: the list is the sorted union of every door
 * group's `routes` (doors/groups/<area>.ts), the router's own door and
 * `groups/planned.ts`, never hand-kept here. A test reads all eight contracts
 * and fails when a route is named there and is neither here nor on its
 * explicit not-yet-built list (tests/diagnostics.test.ts), so a new door
 * updates its group, then runs gen:ids for the fixture and the app's
 * `Diagnostics.Route` (DG.ids-00; plan §2).
 */
export const V2_ROUTE_TEMPLATES = allRouteTemplates() as [string, ...string[]];

/** Beta 1's screens (first-ship.md): the new journal and gate, the old screens as one id each, and first run's two (FR.doors). */
export const DIAGNOSTIC_SCREENS = [
  'sign_in',
  'invite_gate',
  'waitlist',
  'youre_in',
  'update_required',
  'journal',
  'brief',
  'entries',
  'entry',
  'settings',
  'legacy.onboarding',
  'legacy.podcasts',
  'legacy.goals',
  'legacy.you',
  'legacy.settings',
  'first_run',
  'first_episode',
] as const;

export const DIAGNOSTIC_SHEETS = [
  'player',
  'message_menu',
  'send_report',
  'share_invite',
] as const;

/** Named controls, never their label text. */
export const DIAGNOSTIC_CONTROLS = [
  'sign_in.apple',
  'invite.redeem',
  'invite.join_waitlist',
  'youre_in.begin',
  'update.open_store',
  'composer.send',
  'composer.mic_start',
  'composer.mic_stop',
  'composer.mic_cancel',
  'message.retry',
  'message.menu',
  'brief.play',
  'brief.pause',
  'brief.skip_back',
  'brief.skip_forward',
  'brief.scrub',
  'brief.enable',
  'guess.right',
  'guess.not_quite',
  'drawer.open',
  'drawer.close',
  'entries.open_entry',
  'entry.back',
  'settings.open',
  'report.open',
  'report.send',
  'report.shake_switch',
  'state.try_again',
  'first_run.send',
  'first_episode.play',
  'first_episode.continue',
] as const;

/** `Flows.Failure.Kind` in the app (Platform/Flows/FlowTypes.swift), snake_case. */
export const DIAGNOSTIC_FAILURES = [
  'network',
  'server',
  'not_found',
  'rate_limited',
  'spend_limited',
  'update_required',
  'signed_out',
  'invite_required',
  'suspended',
  'invalid_credentials',
  'invite_invalid',
  'invite_used',
  'invite_expired',
  'invalid',
  'unknown',
] as const;
