/**
 * How much a caller may send, and which websites may call us (security pass 29 Dec).
 *
 * A stranger's request is read into memory before we know who they are, so before sign-in the cap is
 * GENERAL_JSON_LIMIT. The routes that carry a phone's bulk uploads skip that parser and use bulkJson,
 * mounted after their sign-in.
 */
import type { CorsOptions } from 'cors';
import express, { type RequestHandler } from 'express';

/** Twice the longest journal entry (20,000 characters) with every character escaped. */
export const GENERAL_JSON_LIMIT = '256kb';
export const BULK_JSON_LIMIT = '10mb';

/** Same paths as the bulkJson mounts in app.ts. */
const BULK_PATHS = ['/content', '/integrations', '/v2/sources'];
/** Express matches mounts in any case ("/V2/Sources"), so this does too: a miss would only mean the smaller cap. */
const isBulk = (path: string) => {
  const p = path.toLowerCase();
  return BULK_PATHS.some((b) => p === b || p.startsWith(`${b}/`));
};

export function generalJson(): RequestHandler {
  const parse = express.json({ limit: GENERAL_JSON_LIMIT });
  return function generalJsonParser(req, res, next) {
    if (isBulk(req.path)) next();
    else parse(req, res, next);
  };
}

export const bulkJson = (): RequestHandler => express.json({ limit: BULK_JSON_LIMIT });

/**
 * Browsers may read our answers only from our own websites. The app isn't a browser, and the admin
 * dashboard and link pages are served from this same address, so none of them need to be listed.
 */
export function siteCors(origins: readonly string[]): CorsOptions {
  return { origin: [...origins], methods: ['GET', 'POST'], allowedHeaders: ['Content-Type'], maxAge: 3600 };
}

/** The 4xx body-parser put on a caller's mistake (too large, not JSON), or null for a fault of ours. */
export function clientMistake(err: unknown): number | null {
  const e = err as { status?: unknown; expose?: unknown } | null;
  return typeof e?.status === 'number' && e.status >= 400 && e.status < 500 && e.expose === true ? e.status : null;
}
