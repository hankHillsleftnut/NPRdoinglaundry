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

export * from './lists.js';
