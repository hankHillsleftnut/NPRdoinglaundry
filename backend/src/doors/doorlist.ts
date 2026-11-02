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
 * with parameters would be ambiguous, so it throws rather than guess; so does a
 * sub-app (`app.use('/v2/x', express())`) or a method the list can't name.
 * Routers must be passed to `use` directly: a hand-written wrapper
 * (`(req, res, next) => router(req, res, next)`) hides its doors.
 */
export interface Door {
  method: 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE';
  path: string;
}

interface Layer {
  regexp: RegExp;
  keys: unknown[];
  route?: { path: string | string[]; methods: Record<string, boolean> };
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
      // `get(['/one', '/two'], h)` is two doors; anything but strings (a regexp) can't be named.
      const paths = Array.isArray(layer.route.path) ? layer.route.path : [layer.route.path];
      for (const p of paths) {
        if (typeof p !== 'string') throw new Error(`doorlist: a route path the list can't name under ${prefix}: ${String(p)}`);
        const path = prefix + (p === '/' ? '' : p);
        const unnamed = Object.keys(layer.route.methods).filter((m) => !METHODS.some((known) => known.toLowerCase() === m));
        if (unnamed.length > 0 && isV2(path)) throw new Error(`doorlist: ${path} has methods the list can't name (${unnamed.join(', ')})`);
        for (const method of METHODS) if (layer.route.methods[method.toLowerCase()]) into.push({ method, path });
      }
      continue;
    }
    const nested = stackOf(layer.handle);
    if (nested) {
      walk(nested, prefix + mountPrefixOf(layer), into);
    } else if ((layer.handle as { name?: string } | null)?.name === 'mounted_app' && isV2(prefix + mountPrefixOf(layer))) {
      // Express wraps a sub-app in a `mounted_app` function with no stack: its doors would vanish silently.
      throw new Error(`doorlist: a sub-app mounted at ${layer.regexp} can't be read, so its doors would be missed`);
    }
    // Anything else is plain middleware (a body parser, the auth, the 404 fall-through): not a door.
  }
}

const isV2 = (path: string): boolean => path === '/v2' || path.startsWith('/v2/');

/**
 * The mounted `/v2` routes in registration order, each once: the order decides
 * which handler wins (`/entries/today` must be mounted before `/entries/:id`).
 */
export function listV2DoorsInMountOrder(app: Express | Router): Door[] {
  const root = stackOf((app as { _router?: unknown })._router ?? app);
  if (!root) throw new Error('doorlist: the app has no router yet');
  const all: Door[] = [];
  walk(root, '', all);
  const seen = new Set<string>();
  return all.filter((d) => isV2(d.path)).filter((d) => (seen.has(`${d.method} ${d.path}`) ? false : (seen.add(`${d.method} ${d.path}`), true)));
}

/** The mounted `/v2` routes, sorted by path then method, each once. */
export function listV2Doors(app: Express | Router): Door[] {
  return [...listV2DoorsInMountOrder(app)].sort((a, b) => (a.path < b.path ? -1 : a.path > b.path ? 1 : METHODS.indexOf(a.method) - METHODS.indexOf(b.method)));
}

/** True when the `:param` template would answer a request for the static `path` (same length, params swallow literals). */
export function captures(param: string, path: string): boolean {
  const a = param.split('/');
  const b = path.split('/');
  return a.length === b.length && a.every((s, i) => s === b[i] || (s.startsWith(':') && !b[i]!.startsWith(':')));
}
