import { createHash, timingSafeEqual } from 'node:crypto';
import type { Request, Response, Router } from 'express';
import { z } from 'zod';
import { DoorError, sendError, type DoorErrorCode } from '../doors/errors.js';
import { devTestIdentity } from '../services/dev-test-user.js';
import type { SessionRouteDeps } from './routes.js';
import { startSession } from './store.js';

/**
 * `POST /v2/auth/test` (B.test-signin): a session for a TEST account, so an agent can run a debug build
 * signed in on the simulator. It answers exactly what `/v2/auth/apple` answers (contract 00 §3).
 *
 * Four locks, all of which must hold:
 *   1. The route exists only when `TEST_SIGNIN_SECRET` is set (32 characters or more: utils/config.ts). Unset, which is the
 *      default everywhere, nothing is mounted and the path answers like any unknown `/v2` path.
 *   2. The caller must send that secret. It is compared in constant time, and a wrong one is the same
 *      `invalid_credentials` a bad Apple token gets. Tries are limited per address like every public door.
 *   3. It can only ever reach an account whose Apple subject starts with `dev-test-user:` (the same
 *      identity `services/dev-test-user.ts` and the staging seed use). A real Apple or Google subject never
 *      starts that way, so no real person's account can be opened through this door, with or without the secret.
 *
 *   4. Only the keys on a short list can be opened (`TEST_SIGNIN_KEYS`, five names by default), so the secret
 *      can never be used to fill the database with accounts.
 *
 * A new test account starts where every new account starts (`waitlisted`); this door never changes access.
 * The door's body never reaches a bug report either: services/telemetry.ts keeps sign-in bodies out of Sentry.
 * Neither the secret nor a token is ever logged: the log line is the door's name, the user id and the status.
 */
/** A shorter secret is not a secret: the door refuses to exist with one (the same floor as utils/config.ts). */
export const TEST_SIGN_IN_MIN_SECRET_LENGTH = 32;

/**
 * The accounts the door opens when no list is configured. The list is also the ceiling: with the secret, at
 * most this many accounts can ever be made (review finding 4). `TEST_SIGNIN_KEYS` replaces it.
 */
export const DEFAULT_TEST_SIGN_IN_KEYS: readonly string[] = ['agent', 'fresh', 'day-one', 'month', 'new-user'];

export interface TestSignInSettings {
  secret: string;
  /** The account keys the door will open; `DEFAULT_TEST_SIGN_IN_KEYS` when absent. */
  keys?: readonly string[];
}

export const TestSignInBody = z.object({
  secret: z.string().min(1).max(512),
  /** Which test account: the same keys as the staging seed (`fresh`, `day-one`, `month`) or any other name. */
  key: z.string().regex(/^[a-z0-9-]{1,32}$/),
}).strict();

/** Constant-time: both sides are hashed first, so neither the length nor a prefix leaks through timing. */
function sameSecret(sent: string, expected: string): boolean {
  const digest = (value: string) => createHash('sha256').update(value, 'utf8').digest();
  return timingSafeEqual(digest(sent), digest(expected));
}

export type TestSignInDeps = Pick<SessionRouteDeps, 'store' | 'users' | 'limiter' | 'now' | 'secret' | 'log' | 'reportBug' | 'accounts'>;

/** Mounts the door, or does nothing (and says so by returning false) when the secret is too short to be one. */
export function mountTestSignIn(router: Router, deps: TestSignInDeps, settings: TestSignInSettings): boolean {
  const expectedSecret = settings.secret;
  if (expectedSecret.length < TEST_SIGN_IN_MIN_SECRET_LENGTH) return false;
  const allowed = new Set(settings.keys ?? DEFAULT_TEST_SIGN_IN_KEYS);
  const door = 'auth.test';
  router.post('/test', (req: Request, res: Response) => {
    const started = deps.now();
    let userId: string | null = null;
    void (async () => {
      const taken = deps.limiter.take(`ip:${req.ip ?? 'unknown'}`, 'write', started);
      if (!taken.ok) throw new DoorError('rate_limited', { retryAfterSeconds: taken.retryAfterSeconds });
      const parsed = TestSignInBody.safeParse(req.body ?? {});
      if (!parsed.success) throw new DoorError('invalid_request');
      if (!sameSecret(parsed.data.secret, expectedSecret)) throw new DoorError('invalid_credentials');
      // After the secret, so the list of accounts is not something a stranger can probe.
      if (!allowed.has(parsed.data.key)) throw new DoorError('invalid_request');

      const identity = devTestIdentity(parsed.data.key);
      const account = await deps.accounts.findOrCreateApple(identity.appleUserId, { email: identity.email });
      userId = account.userId;
      const user = await deps.users(account.userId);
      if (!user || user.tokenVersion === undefined) throw new Error('auth.test: the account has no token version');

      const session = await startSession(deps.store, { userId: user.id, tokenVersion: user.tokenVersion }, deps.secret, started);
      res.status(200).json({
        success: true,
        data: {
          ...session,
          user: { id: user.id, firstName: user.firstName ?? null, isNew: account.isNew },
          // Unlike Apple's door (where a missing value predates invites), an unknown state here is the lowest one.
          access: { state: user.access ?? 'waitlisted' },
        },
      });
      deps.log.door({ door, userId, status: 200, ms: deps.now() - started });
    })().catch((err: unknown) => {
      if (!(err instanceof DoorError)) {
        try {
          deps.reportBug(err, door);
        } catch {
          // Nowhere left to report to; the client still gets its envelope.
        }
      }
      const sent = sendError(res, err);
      deps.log.door({ door, userId, status: sent.status, code: sent.code as DoorErrorCode, ms: deps.now() - started });
    });
  });
  return true;
}
