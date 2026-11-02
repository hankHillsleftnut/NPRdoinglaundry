import type { Express, Router } from 'express';

/**
 * Every `/v2` route the app mounts, read from the live Express router
 * (BE.doorlist). `docs/team/contracts/fixtures/00/doors.json` is this list
 * as JSON and a test holds the two equal, so a door that is added, renamed or
 * dropped shows up as a contract change (the app's DoorListTests read the same
 * fixture), never as a surprise 404 on a phone.
 *
 * Express 4 keeps the mounts as layers: a route layer carries its template
 * (`/entries/:id`) and methods; a mount layer (`app.use('/v2', router)`) carries
 * only a regexp, inverted here for the static prefixes the app uses. A mount
 * with parameters would be ambiguous, so it throws rather than guess.
 */
export interface Door {
  method: 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE';
  path: string;
}

interface Layer {
  regexp: RegExp;
  keys: unknown[];
  route?: { path: string; methods: Record<string, boolean> };
  handle: unknown;
}

const METHODS: Door['method'][] = ['GET', 'POST', 'PUT', 'PATCH', 'DELETE'];

function stackOf(handle: unknown): Layer[] | null {
  const stack = (handle as { stack?: unknown } | null)?.stack;
  return Array.isArray(stack) ? (stack as Layer[]) : null;
}

/** `/^\/v2\/meta\/?(?=\/|$)/i` → `/v2/meta`; `/^\/?(?=\/|$)/i` → ``. */
function mountPrefixOf(layer: Layer): string {
  if (layer.keys.length > 0) throw new Error(`doorlist: a mount with parameters cannot be inverted: ${layer.regexp}`);
  const source = layer.regexp.source;
  const m = /^\^((?:\\\/[A-Za-z0-9_.-]+)*)\\\/\?\(\?=\\\/\|\$\)$/.exec(source);
  if (!m) throw new Error(`doorlist: an unexpected mount regexp: ${layer.regexp}`);
  return m[1]!.replace(/\\\//g, '/');
}

function walk(layers: Layer[], prefix: string, into: Door[]): void {
  for (const layer of layers) {
    if (layer.route) {
      const path = prefix + (layer.route.path === '/' ? '' : layer.route.path);
      for (const method of METHODS) if (layer.route.methods[method.toLowerCase()]) into.push({ method, path });
      continue;
    }
    const nested = stackOf(layer.handle);
    if (nested) walk(nested, prefix + mountPrefixOf(layer), into);
    // Anything else is plain middleware (a body parser, the auth, the 404 fall-through): not a door.
  }
}

/** The mounted `/v2` routes, sorted by path then method, each once. */
export function listV2Doors(app: Express | Router): Door[] {
  const root = stackOf((app as { _router?: unknown })._router ?? app);
  if (!root) throw new Error('doorlist: the app has no router yet');
  const all: Door[] = [];
  walk(root, '', all);
  const seen = new Set<string>();
  return all
    .filter((d) => d.path === '/v2' || d.path.startsWith('/v2/'))
    .filter((d) => (seen.has(`${d.method} ${d.path}`) ? false : (seen.add(`${d.method} ${d.path}`), true)))
    .sort((a, b) => (a.path < b.path ? -1 : a.path > b.path ? 1 : METHODS.indexOf(a.method) - METHODS.indexOf(b.method)));
}
