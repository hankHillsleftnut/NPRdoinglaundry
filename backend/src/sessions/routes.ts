import { Router, type Request, type RequestHandler, type Response } from 'express';
import { z } from 'zod';
import type { UserLookup } from '../middleware/auth.js';
import { DoorError, sendError, type DoorErrorCode } from '../doors/errors.js';
import type { Limiter } from '../doors/limits.js';
import type { DoorLogLine } from '../utils/log.js';
import type { AppleSignIn } from '../services/apple-auth.js';
import { APPLE_SIGN_IN_MAX_DURATION_MS } from '../services/apple-auth.js';
import type { GoogleSignIn } from '../services/google-auth.js';
import { GOOGLE_SIGN_IN_MAX_DURATION_MS } from '../services/google-auth.js';
import { isRejectedAppleToken } from '../services/apple-errors.js';
import type { KeepAppleToken } from '../services/apple-tokens.js';
import { startSession, type SessionStore } from './store.js';
import { accessTokenSubject, hashNonce, hashRefreshToken, issueAccessToken, newRefreshToken, openGrace, sealGrace } from './tokens.js';
import { mountTestSignIn, type TestSignInSettings } from './test-signin.js';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * `POST /v2/auth/apple` and `POST /v2/auth/refresh` (public) and
 * `POST /v2/auth/signout` (signed in), contract 00 §3 (BE0.4b, BE0.4c).
 *
 * Refresh trades a refresh token for a new pair and retires the old one. A
 * retry of the same token within 30 seconds gets the same pair (a dropped
 * response must not sign the person out); reuse after that ends the device's
 * whole session (someone else has a copy). Anything that isn't a live session
 * is `session_revoked`, and the app signs out. A family issued under an older
 * users.token_version than the person's current one is ended the same way:
 * bumping the version is the kill switch for every token, access and refresh.
 *
 * Neither the refresh token nor its hash is ever logged.
 */
export interface SessionRouteDeps {
  store: SessionStore;
  users: UserLookup;
  limiter: Limiter;
  now: () => number;
  secret: string;
  log: { door(line: DoorLogLine): void };
  /** The signed-in check for signout (the /v2 envelope middleware). */
  auth: RequestHandler;
  /** Our own bugs (an unexpected throw) go here, never to the client. */
  reportBug: (err: unknown, door: string) => void;
  /** Verifies an Apple identity token (services/apple-auth.ts). */
  verifyApple: (identityToken: string) => Promise<AppleSignIn>;
  verifyGoogle: (idToken: string) => Promise<GoogleSignIn>;
  /** Finds or creates the account for an Apple subject. */
  accounts: {
    findOrCreateApple(appleUserId: string, profile: { email?: string; firstName?: string }): Promise<{ userId: string; isNew: boolean }>;
    findOrCreateGoogle(googleUserId: string, profile: { email?: string; firstName?: string }): Promise<{ userId: string; isNew: boolean }>;
  };
  /**
   * Trades the sign-in's authorization code for Apple's refresh token and keeps
   * it sealed on the user, so account deletion can revoke it (BE0.5,
   * services/apple-tokens.ts). Absent when APPLE_REVOKE_ENABLED is off: then
   * the code is dropped and nothing calls Apple. Never fails a sign-in.
   */
  keepAppleToken?: KeepAppleToken;
  /**
   * B.test-signin: the secret and account list of `POST /v2/auth/test` (sessions/test-signin.ts). Absent, which
   * is the default, the route is not mounted at all. It only ever reaches listed `dev-test-user:` accounts.
   */
  testSignIn?: TestSignInSettings;
  /**
   * Whether the person has an account deletion under way or done (migration 044's account_deletion_exists):
   * a refresh refused for that reason answers `account_deleted`, the app's proof the delete landed (1P review M2).
   * Absent in older tests: then every refusal is `session_revoked`, as before.
   */
  deletions?: { exists(userId: string): Promise<boolean> };
}

export const GoogleBody = z.object({
  idToken: z.string().min(1).max(8192),
  rawNonce: z.string().min(16).max(128),
}).strict();

export const AppleBody = z.object({
  identityToken: z.string().min(1).max(8192),
  // Exchanged for Apple's refresh token when APPLE_REVOKE_ENABLED is on (BE0.5); never logged.
  authorizationCode: z.string().min(1).max(1024),
  rawNonce: z.string().min(16).max(128),
  // Cosmetic and optional: never a reason to refuse a sign-in. Unknown name
  // parts are dropped, and a name that doesn't fit is treated as no name.
  fullName: z.object({
    givenName: z.string().max(100).nullable().optional(),
    familyName: z.string().max(100).nullable().optional(),
  }).strip().nullable().optional().catch(null),
  // Accepted and ignored: only the email inside Apple's verified token is stored.
  email: z.unknown().optional(),
}).strict();

/** The contract's sign-in and refresh answer (contract 00 §3). */
export const AuthResponse = z.object({
  accessToken: z.string().min(1),
  refreshToken: z.string().min(1),
  accessTokenExpiresAt: z.string().datetime(),
  user: z.object({ id: z.string().uuid(), firstName: z.string().nullable(), isNew: z.boolean() }).strict(),
  access: z.object({ state: z.enum(['waitlisted', 'approved', 'member', 'staff', 'suspended']) }).strict(),
}).strict();

/** 32 random bytes, base64url: 43 characters. Anything far longer isn't one of ours. */
export const RefreshBody = z.object({
  refreshToken: z.string().min(1).max(128),
  // The last access token, expired or not (1P review M2): names the person when the refresh token no longer can
  // (its row went with the users row), so a deleted account answers `account_deleted`. Never logged.
  accessToken: z.string().min(1).max(4096).optional(),
}).strict();

/**
 * The database's error code from a store failure (`<fn> failed (<code>)`, see check() in store.ts), or
 * undefined. Only the code is taken; the log line re-checks its shape.
 */
function databaseCode(err: unknown): string | undefined {
  return err instanceof Error ? /^[a-z_ ]+ failed \(([A-Z0-9]{5,8})\)$/.exec(err.message)?.[1] : undefined;
}

export function createSessionRouter(deps: SessionRouteDeps): Router {
  const router = Router();
  if (deps.testSignIn) mountTestSignIn(router, deps, deps.testSignIn);

  const respond = (name: string, userId: string | null, started: number, reuse = false) => ({
    ok(res: Response, data: unknown, counts: { failures?: number } = {}) {
      res.status(200).json({ success: true, data });
      deps.log.door({ door: name, userId, status: 200, ms: deps.now() - started, ...counts });
    },
    fail(res: Response, err: unknown) {
      if (!(err instanceof DoorError)) {
        try {
          deps.reportBug(err, name);
        } catch {
          // Nowhere left to report to; the client still gets its envelope.
        }
      }
      const sent = sendError(res, err);
      const dbCode = sent.code === 'internal' ? databaseCode(err) : undefined;
      deps.log.door({
        door: name, userId, status: sent.status, code: sent.code as DoorErrorCode, ms: deps.now() - started, ...(reuse ? { reuse: true } : {}),
        ...(dbCode ? { dbCode } : {}),
      });
    },
  });

  /**
   * POST /v2/auth/apple (public): sign in with Apple. The token is verified
   * (Apple's keys, issuer, audience, RS256), its nonce must be the hash of
   * the raw nonce the app sent and is accepted once, and the account is the
   * Apple subject's (created on first sign-in with the name Apple sends once).
   */
  router.post('/apple', (req: Request, res: Response) => {
    const started = deps.now();
    let userId: string | null = null;
    const out = () => respond('auth.apple', userId, started);
    void (async () => {
      const taken = deps.limiter.take(`ip:${req.ip ?? 'unknown'}`, 'write', started);
      if (!taken.ok) throw new DoorError('rate_limited', { retryAfterSeconds: taken.retryAfterSeconds });
      const parsed = AppleBody.safeParse(req.body ?? {});
      if (!parsed.success) throw new DoorError('invalid_request');
      const body = parsed.data;

      let verified: AppleSignIn;
      try {
        verified = await deps.verifyApple(body.identityToken);
      } catch (err) {
        if (isRejectedAppleToken(err)) throw new DoorError('invalid_credentials');
        throw err;
      }
      // The nonce binds this token to this sign-in attempt, once (replay protection).
      if (!verified.nonce || verified.nonce !== hashNonce(body.rawNonce)) throw new DoorError('invalid_credentials');
      // A slow key fetch or nonce RPC must not outlive the verifier's replay margin.
      if (deps.now() - started > APPLE_SIGN_IN_MAX_DURATION_MS) throw new DoorError('upstream_timeout');
      const nonceUsed = await deps.store.useNonce(verified.nonce, new Date(started).toISOString());
      if (!nonceUsed) throw new DoorError('invalid_credentials');
      // The nonce is spent: a retryable timeout would replay a dead body. Require a fresh sign-in.
      if (deps.now() - started > APPLE_SIGN_IN_MAX_DURATION_MS) throw new DoorError('invalid_credentials');

      // Only Apple's verified email; the copy the app passes along is unverified.
      const email = verified.email;
      const firstName = body.fullName?.givenName ?? undefined;
      const account = await deps.accounts.findOrCreateApple(verified.appleUserId, {
        ...(email ? { email } : {}),
        ...(firstName ? { firstName } : {}),
      });
      userId = account.userId;
      const user = await deps.users(account.userId);
      if (!user || user.tokenVersion === undefined) throw new Error('auth.apple: the account has no token version (is migration 005 applied?)');

      // BE0.5: the code lives ~5 minutes and works once, so it is exchanged now.
      // Any failure only shows as a count on this line; the sign-in goes ahead.
      let appleTokenFailures = 0;
      const keep = deps.keepAppleToken;
      if (keep) {
        const kept = await Promise.resolve()
          .then(() => keep(user.id, verified.appleUserId, body.authorizationCode))
          .catch(() => false);
        if (kept !== true) appleTokenFailures = 1;
      }

      const session = await startSession(deps.store, { userId: user.id, tokenVersion: user.tokenVersion }, deps.secret, started);
      out().ok(res, {
        ...session,
        user: { id: user.id, firstName: user.firstName ?? null, isNew: account.isNew },
        // users.access (BE0.12); before migration 007 everyone was a member.
        access: { state: user.access ?? 'member' },
      }, appleTokenFailures > 0 ? { failures: appleTokenFailures } : {});
    })().catch((err: unknown) => out().fail(res, err));
  });

  router.post('/google', (req: Request, res: Response) => {
    const started = deps.now();
    let userId: string | null = null;
    const out = () => respond('auth.google', userId, started);
    void (async () => {
      const taken = deps.limiter.take(`ip:${req.ip ?? 'unknown'}`, 'write', started);
      if (!taken.ok) throw new DoorError('rate_limited', { retryAfterSeconds: taken.retryAfterSeconds });
      const parsed = GoogleBody.safeParse(req.body ?? {});
      if (!parsed.success) throw new DoorError('invalid_request');
      const body = parsed.data;
      let verified: GoogleSignIn;
      try {
        verified = await deps.verifyGoogle(body.idToken);
      } catch (err) {
        if (isRejectedAppleToken(err)) throw new DoorError('invalid_credentials');
        // Google's keys did not arrive in time; no nonce has been spent, so retry is safe.
        if ((err as { code?: unknown } | null)?.code === 'ERR_JWKS_TIMEOUT') throw new DoorError('upstream_timeout');
        throw err;
      }
      if (!verified.nonce || verified.nonce !== hashNonce(body.rawNonce)) throw new DoorError('invalid_credentials');
      // A slow key fetch or nonce RPC must not outlive the verifier's replay margin.
      if (deps.now() - started > GOOGLE_SIGN_IN_MAX_DURATION_MS) throw new DoorError('upstream_timeout');
      const nonceUsed = await deps.store.useNonce(verified.nonce, new Date(started).toISOString());
      if (!nonceUsed) throw new DoorError('invalid_credentials');
      // The nonce is spent: a retryable timeout would replay a dead body. Require a fresh sign-in.
      if (deps.now() - started > GOOGLE_SIGN_IN_MAX_DURATION_MS) throw new DoorError('invalid_credentials');
      // Identity is the Google subject only; matching emails never link accounts.
      const account = await deps.accounts.findOrCreateGoogle(verified.googleUserId, {
        ...(verified.email ? { email: verified.email } : {}),
        ...(verified.firstName ? { firstName: verified.firstName } : {}),
      });
      userId = account.userId;
      const user = await deps.users(userId);
      if (!user || user.tokenVersion === undefined) throw new Error('auth.google: the account has no token version');
      const session = await startSession(deps.store, { userId: user.id, tokenVersion: user.tokenVersion }, deps.secret, started);
      out().ok(res, {
        ...session,
        user: { id: user.id, firstName: user.firstName ?? null, isNew: account.isNew },
        access: { state: user.access ?? 'member' },
      });
    })().catch((err: unknown) => out().fail(res, err));
  });

  router.post('/refresh', (req: Request, res: Response) => {
    const started = deps.now();
    let ownerId: string | null = null;
    let reuse = false;
    const out = () => respond('auth.refresh', ownerId, started, reuse);
    void (async () => {
      // Public: limited per address (behind Render's one trusted proxy).
      const taken = deps.limiter.take(`ip:${req.ip ?? 'unknown'}`, 'write', started);
      if (!taken.ok) throw new DoorError('rate_limited', { retryAfterSeconds: taken.retryAfterSeconds });

      const parsed = RefreshBody.safeParse(req.body ?? {});
      if (!parsed.success) throw new DoorError('invalid_request');
      const tokenHash = hashRefreshToken(parsed.data.refreshToken);

      // A refusal because the account is being (or was) deleted says so: `account_deleted` is the app's proof that
      // its delete landed; `session_revoked` (reuse, an expired family, a sign-out) never is. A lookup that fails
      // throws (internal), which the app reads as "no answer", never as either.
      const deleted = async (userId: string | null) => userId !== null && deps.deletions !== undefined && UUID.test(userId)
        && await deps.deletions.exists(userId);
      const owner = await deps.store.ownerOf(tokenHash);
      if (!owner) {
        // Gone with the users row: only the last access token can still name the person.
        const subject = parsed.data.accessToken ? accessTokenSubject(parsed.data.accessToken, deps.secret) : null;
        throw new DoorError(await deleted(subject) ? 'account_deleted' : 'session_revoked');
      }
      ownerId = owner.userId;
      const user = await deps.users(ownerId);
      if (!user || user.tokenVersion === undefined) throw new DoorError(await deleted(ownerId) ? 'account_deleted' : 'session_revoked');
      // The kill switch: a bumped token_version ends this family before any successor is minted. Only the
      // deletion lock bumps it (028), so this is a deletion, confirmed against its record.
      if (owner.tokenVersion < user.tokenVersion) {
        await deps.store.revoke(tokenHash, new Date(started).toISOString());
        throw new DoorError(await deleted(ownerId) ? 'account_deleted' : 'session_revoked');
      }

      const next = newRefreshToken();
      const result = await deps.store.rotate({
        tokenHash, newHash: next.hash, nowIso: new Date(started).toISOString(), refreshCiphertext: sealGrace(next.plain, deps.secret),
      });
      if (result.outcome === 'revoked') {
        // A refresh token used again after its grace window: someone else may hold a copy.
        reuse = result.reuse === true;
        // A deletion that locked the family after the version read above (CodeRabbit on #391) still says so.
        throw new DoorError(await deleted(ownerId) ? 'account_deleted' : 'session_revoked');
      }

      // A retry inside the grace window gets the same successor refresh token;
      // either way the access token is freshly issued (none is ever stored).
      const refreshToken = result.outcome === 'rotated' ? next.plain : openGrace(result.refreshCiphertext, deps.secret);
      const access = issueAccessToken({ userId: user.id, tokenVersion: user.tokenVersion }, deps.secret, started);
      const pair = { accessToken: access.token, refreshToken, accessTokenExpiresAt: access.expiresAt };
      out().ok(res, {
        ...pair,
        user: { id: user.id, firstName: user.firstName ?? null, isNew: false },
        // users.access (BE0.12); before migration 007 everyone was a member.
        access: { state: user.access ?? 'member' },
      });
    })().catch((err: unknown) => out().fail(res, err));
  });

  router.post('/signout', deps.auth, (req: Request, res: Response) => {
    const started = deps.now();
    const userId = req.user?.id ?? null;
    const out = respond('auth.signout', userId, started);
    void (async () => {
      if (!userId) throw new DoorError('unauthenticated');
      const taken = deps.limiter.take(userId, 'write', started);
      if (!taken.ok) throw new DoorError('rate_limited', { retryAfterSeconds: taken.retryAfterSeconds });
      const parsed = RefreshBody.safeParse(req.body ?? {});
      if (!parsed.success) throw new DoorError('invalid_request');
      const tokenHash = hashRefreshToken(parsed.data.refreshToken);
      // Only your own device: another person's session is not found, never ended.
      const owner = await deps.store.ownerOf(tokenHash);
      if (owner !== null && owner.userId !== userId) throw new DoorError('not_found');
      if (owner) await deps.store.revoke(tokenHash, new Date(started).toISOString());
      // Signing out a session that's already gone is still "signed out".
      out.ok(res, { signedOut: true });
    })().catch((err: unknown) => out.fail(res, err));
  });

  return router;
}
