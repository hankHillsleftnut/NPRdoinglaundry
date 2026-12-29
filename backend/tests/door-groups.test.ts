import assert from 'node:assert/strict';
import test from 'node:test';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import express, { Router } from 'express';
import { listV2Doors } from '../src/doors/doorlist.js';
import type { DoorFactory } from '../src/doors/door.js';
import { groups, ROUTER_ROUTES, allRouteTemplates as allTemplatesIncludingImports } from '../src/doors/groups/index.js';
import { PLANNED_ROUTES } from '../src/doors/groups/planned.js';
import type { V2RouterDeps } from '../src/doors/groups/group.js';
import { createV2Router } from '../src/doors/router.js';
import { V2_ROUTE_TEMPLATES } from '../src/diagnostics/ids.js';

/**
 * P.split.server acceptance: the `/v2` router is a loop over `doors/groups/`,
 * each group owns exactly the routes it says it does, and the union is the
 * 41 templates the app and the diagnostics fixture already pin. Nothing moves.
 */

/** The 44 templates the day before the split (ids.ts @ 94a97e4d) less the three jobs doors CT.03-first moved to a later door (41), pinned so a group can't lose or invent a route. */
// Keep the existing template count independent of the three additive import doors.
const allRouteTemplates = () => allTemplatesIncludingImports().filter((route) => !IMPORT_TEMPLATES.includes(route));
const IMPORT_TEMPLATES = ['/v2/imports', '/v2/imports/:id', '/v2/imports/:id/complete'];

const PINNED_TEMPLATES = [
  '/v2/access',
  '/v2/account',
  '/v2/auth/apple',
  '/v2/auth/google',
  '/v2/auth/refresh',
  '/v2/auth/signout',
  '/v2/briefs',
  '/v2/briefs/:id',
  '/v2/briefs/enabled',
  '/v2/briefs/latest',
  '/v2/conversation',
  '/v2/conversation/stream',
  '/v2/corrections',
  '/v2/corrections/confirm',
  '/v2/devices',
  '/v2/devices/:token',
  '/v2/diagnostics',
  '/v2/entitlement',
  '/v2/entries',
  '/v2/entries/:id',
  '/v2/entries/:id/took',
  '/v2/entries/today',
  '/v2/episodes/:id',
  '/v2/episodes/:id/claims/:claimId',
  '/v2/episodes/:id/feedback',
  '/v2/events',
  '/v2/feedback',
  '/v2/goals',
  '/v2/goals/read',
  '/v2/guesses',
  '/v2/guesses/:id',
  '/v2/guesses/:id/why',
  '/v2/invites/check',
  '/v2/invites/mine',
  '/v2/invites/redeem',
  '/v2/journal/messages',
  '/v2/knows-you',
  '/v2/meta',
  '/v2/notifications/preferences',
  '/v2/onboarding/answers',
  '/v2/onboarding/complete',
  '/v2/onboarding/dreaming',
  '/v2/onboarding/goals',
  '/v2/onboarding/reflect',
  '/v2/podcasts',
  '/v2/shares',
  '/v2/sources',
  '/v2/sources/:id/batches',
  '/v2/sources/:id/connect',
  '/v2/sources/:id/connected',
  '/v2/threads',
  '/v2/threads/:id',
  '/v2/threads/:id/messages',
  '/v2/threads/:id/messages/:mid/reply',
  // F338: Retro's real voice for short lines.
  '/v2/voice/speak',
  '/v2/waitlist',
  // BE5.know (after the split): the first You door.
  '/v2/you/claims/:kind/:id/verdict',
  '/v2/you/nodes/:kind/:id',
  '/v2/you/portrait',
  '/v2/you/search',
  '/v2/you/search/sources',
  '/v2/you/understanding',
  '/v2/you/sources/:kind/:id',
];

/** A door factory that registers a plain pass-through handler: the test only reads what was mounted. */
const fakeDoor = ((spec: { name: string }) => {
  const handler = (_req: express.Request, _res: express.Response, next: express.NextFunction) => next();
  return Object.assign(handler, { doorName: spec.name });
}) as unknown as DoorFactory;

/** Deps no handler is ever asked for: mounting must read none of them eagerly. */
const noDeps = {} as unknown as V2RouterDeps;

/** The unique `/v2` path templates a router mounts, in Express's own words. */
function mountedTemplates(router: Router): string[] {
  const app = express();
  app.use('/v2', router);
  return [...new Set(listV2Doors(app).map((d) => d.path))].sort();
}

test('(a) router.ts imports no mount*Doors: the groups are the only way a door reaches /v2', () => {
  const source = readFileSync(join(__dirname, '..', 'src', 'doors', 'router.ts'), 'utf8');
  const imports = source.split('\n').filter((line) => /^\s*import\b/.test(line));
  for (const line of imports) assert.doesNotMatch(line, /mount/i, line);
  assert.doesNotMatch(source, /from '\.\.\/(invites|briefs|guesses|entries|account|podcasts|onboarding|corrections)\//, 'router.ts reaches a door module directly');
  assert.match(source, /for \(const group of groups\)/, 'router.ts mounts the groups in a loop');
});

test('(b) each group mounts exactly the routes it declares, as /v2 templates with ids.ts param names', () => {
  assert.equal(groups.length, 20, 'invites, briefs, entries, guesses, account, podcasts, onboarding, corrections, you, sources, conversation, imports, devices, shares, goals, threads, notifications, voice, usage, feedback');
  assert.deepEqual(groups.map((g) => g.name), ['invites', 'briefs', 'entries', 'guesses', 'account', 'podcasts', 'onboarding', 'corrections', 'you', 'sources', 'conversation', 'imports', 'devices', 'shares', 'goals', 'threads', 'notifications', 'voice', 'usage', 'feedback'], 'mount order is the order of the day before the split (corrections last, where BE1.7 mounted it), then the groups added since');
  for (const group of groups) {
    const router = Router();
    group.mount(router, fakeDoor, noDeps);
    assert.deepEqual(mountedTemplates(router), [...group.routes].sort(), `${group.name} mounts what it declares and nothing else`);
    for (const route of group.routes) {
      assert.match(route, /^\/v2\//, route);
      for (const segment of route.split('/').slice(2)) assert.match(segment, /^(:[a-z][A-Za-z]*|[a-z][a-z-]*)$/, route);
    }
  }
});

test('(b) the whole router is the groups plus its own two doors, in order, and the 404 tail last', () => {
  const router = createV2Router(fakeDoor, noDeps);
  const mounted = mountedTemplates(router);
  const expected = [...new Set([...ROUTER_ROUTES, ...groups.flatMap((g) => [...g.routes])])].sort();
  assert.deepEqual(mounted.filter((p) => p !== '/v2/ping'), expected, 'every group route is on the live router, and only those (plus /v2/ping)');
  assert.ok(mounted.includes('/v2/ping'), 'the sample door stays');
  // The last layer is the 404 tail: a plain middleware with no route and no router behind it.
  const stack = (router as unknown as { stack: Array<{ route?: unknown; handle: unknown }> }).stack;
  const last = stack[stack.length - 1]!;
  assert.equal(last.route, undefined, 'the tail is not a route');
  assert.equal((last.handle as { stack?: unknown }).stack, undefined, 'the tail is not a router');
});

test('(c) the union of every group, the router and planned equals the pinned 63 templates, sorted, no duplicates', () => {
  const union = allRouteTemplates();
  assert.equal(union.length, 63);
  assert.deepEqual(union, [...PINNED_TEMPLATES].sort());
  assert.deepEqual(allTemplatesIncludingImports(), [...PINNED_TEMPLATES, ...IMPORT_TEMPLATES].sort());
  assert.deepEqual([...V2_ROUTE_TEMPLATES], allTemplatesIncludingImports(), 'ids.ts is the union, nothing hand-kept');
  const everyList = [...ROUTER_ROUTES, ...PLANNED_ROUTES, ...groups.flatMap((g) => [...g.routes])];
  assert.equal(new Set(everyList).size, everyList.length, 'a route belongs to exactly one list');
  for (const group of groups) for (const route of group.routes) assert.ok(!PLANNED_ROUTES.includes(route), `${route} has a door: take it off planned`);
});

test('route templates equal diagnostics, the contract fixture and the generated app enum', () => {
  const fixture = JSON.parse(readFileSync(join(__dirname, '../../docs/team/contracts/fixtures/00/diagnostics.ids.json'), 'utf8')) as { routes: string[] };
  const swift = readFileSync(join(__dirname, '../../Retrospect/Retrospect/Platform/Diagnostics/DiagnosticsIds.generated.swift'), 'utf8');
  const appRoutes = [...swift.matchAll(/case \w+ = "(\/v2\/[^"\n]+)"/g)].map(match => match[1]!).sort();
  assert.deepEqual(fixture.routes, allTemplatesIncludingImports());
  assert.deepEqual(appRoutes, allTemplatesIncludingImports());
  assert.deepEqual([...V2_ROUTE_TEMPLATES], allTemplatesIncludingImports());
});
