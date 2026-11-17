import { Router, type Request, type Response } from 'express';
import { DoorError, sendError } from './errors.js';
import type { Limiter } from './limits.js';
import { APP_VERSION_PATTERN, callerKind, type DoorLogLine } from '../utils/log.js';
import type { AppVersions } from './versions.js';
import type { BuildInfo } from './build-info.js';
import type { BrainStamp } from './brain-stamp.js';

/**
 * `GET /v2/meta` (public; contract 00 §5): the version floor, the newest
 * version, the server's clock and where it runs, so a test build can show
 * which server it's on and an old build can be sent to update before it
 * signs in. No token, no user, no database; limited per address. This door
 * never answers update_required: it is how an old app learns that it is one.
 * It also says which commit is running and when it was built (BE.meta-sha), so
 * a deploy is proven by the stamp, not guessed; the brain's stamp rides along
 * (brain-stamp.ts: cached, short timeout, `unknown` on any error).
 * Its log line carries the caller's app version and kind (B07), so a poller can be named from the log.
 */
export interface MetaRouteDeps {
  versions: AppVersions;
  build: BuildInfo;
  brain: BrainStamp;
  limiter: Limiter;
  now: () => number;
  log: { door(line: DoorLogLine): void };
}

export interface MetaResponse {
  minVersion: string;
  latestVersion: string;
  serverTime: string;
  environment: AppVersions['environment'];
  /** The running git SHA, or `unknown`. */
  commit: string;
  /** When it was built (UTC ISO), or `unknown`. */
  builtAt: string;
  /** The brain's stamp from its private `/health`; each `unknown` when it can't be read. */
  brain: BuildInfo;
}

export function createMetaRouter(deps: MetaRouteDeps): Router {
  const router = Router();
  router.get('/', async (req: Request, res: Response) => {
    const started = deps.now();
    // B07: every meta line says who asked (the app sends X-App-Version; a script or monitor does not).
    const header = req.header('X-App-Version');
    const who = { ...(header !== undefined && APP_VERSION_PATTERN.test(header) ? { appVersion: header } : {}), client: callerKind(req.header('User-Agent')) };
    const taken = deps.limiter.take(`ip:${req.ip ?? 'unknown'}`, 'read', started);
    if (!taken.ok) {
      const sent = sendError(res, new DoorError('rate_limited', { retryAfterSeconds: taken.retryAfterSeconds }));
      deps.log.door({ door: 'meta', userId: null, status: sent.status, code: sent.code, ms: deps.now() - started, ...who });
      return;
    }
    const data: MetaResponse = {
      minVersion: deps.versions.minVersion,
      latestVersion: deps.versions.latestVersion,
      serverTime: new Date(started).toISOString(),
      environment: deps.versions.environment,
      commit: deps.build.commit,
      builtAt: deps.build.builtAt,
      brain: await deps.brain.read(),
    };
    res.setHeader('Cache-Control', 'no-store');
    res.status(200).json({ success: true, data });
    deps.log.door({ door: 'meta', userId: null, status: 200, ms: deps.now() - started, ...who });
  });
  return router;
}
