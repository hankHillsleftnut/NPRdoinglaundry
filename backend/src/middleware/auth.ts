import type { NextFunction, Request, RequestHandler, Response } from 'express';
import jwt from 'jsonwebtoken';
import { config } from '../utils/config.js';
import { supabaseAdmin, Tables } from '../utils/supabase.js';
import type { AuthUser, JWTPayload } from '../types/index.js';
import { getOrCreateUserWith, type UsersClient } from '../services/users.js';
import { DoorError, sendError } from '../doors/errors.js';
import { verifyAccessToken } from '../sessions/tokens.js';
import { ACCESS_STATES, type AccessState } from '../access/store.js';

// Extend Express Request type to include user
declare global {
  namespace Express {
    interface Request {
      user?: AuthUser;
    }
  }
}

/** Finds a signed-in user by id: null when there is no such user; throws when it can't tell. */
export type UserLookup = (userId: string) => Promise<AuthUser | null>;

/** Postgres: the column being read does not exist. */
const UNDEFINED_COLUMN = '42703';

/**
 * The real lookup: one round trip to the users table per authenticated request.
 *
 * Reads users.access (migration 007) and users.token_version (005). If the
 * server reaches production before a migration does, its column is missing:
 * the lookup falls back to the columns that exist and logs once, so sign-ins
 * keep working. Before 005, new access tokens are refused (no version to check
 * them against), the safe side. Before 007 there is no access state, and the
 * gate lets everyone through as before (everyone was grandfathered as a member).
 */
const COLUMN_SETS = [
  'id, apple_user_id, email, token_version, first_name, access',
  'id, apple_user_id, email, token_version, first_name',
  'id, apple_user_id, email',
] as const;
const FALLBACK_WARNINGS = [
  '[auth] users.access is missing: migration 007 is not applied. Everyone passes the invite gate.',
  '[auth] users.token_version is missing: migration 005 is not applied. Only old tokens can sign in.',
];
const warned = new Set<number>();
function warnOnce(i: number): void {
  if (warned.has(i)) return;
  warned.add(i);
  console.warn(FALLBACK_WARNINGS[i]);
}

/** The slice of supabase-js the lookup uses. */
export interface UserRowsClient {
  from(table: string): {
    select(columns: string): {
      eq(column: string, value: string): {
        maybeSingle(): PromiseLike<{ data: unknown; error: { code?: string } | null }>;
      };
    };
  };
}

/**
 * How long the column set that last worked is used first (B6). On a database missing the newest column every
 * authenticated request paid one or two failing reads before the one that works. Not for ever: a migration
 * applied while the server runs is picked up at the next look. What is read is never cached, only which
 * columns to ask for, so a bumped token_version or a changed access state still counts on the very next request.
 */
export const COLUMN_SET_TTL_MS = 5 * 60_000;

export function userLookupWith(db: UserRowsClient, opts: { now?: () => number } = {}): UserLookup {
  const now = opts.now ?? Date.now;
  /** The first column set this database answered, and when that was learned. */
  let known: { from: number; at: number } | null = null;
  return async (userId) => {
    const read = (columns: string) => db.from(Tables.USERS).select(columns).eq('id', userId).maybeSingle();
    // Newest schema first; each fallback is a migration not yet applied.
    let found: { data: unknown; error: { code?: string } | null } | null = null;
    const from = known && now() - known.at < COLUMN_SET_TTL_MS ? known.from : 0;
    for (let i = from; i < COLUMN_SETS.length; i++) {
      found = await read(COLUMN_SETS[i]!);
      if (found.error?.code !== UNDEFINED_COLUMN || i === COLUMN_SETS.length - 1) {
        // Remembered only once the database answered with those columns; any other failure teaches nothing.
        // A set that worked because it was remembered keeps its time, so the newest set is tried again when it runs out.
        if (!found.error && i === 0) known = null;
        else if (!found.error && from === 0) known = { from: i, at: now() };
        break;
      }
      warnOnce(i);
    }
    const { data, error } = found!;
    if (error) throw new Error(`user lookup failed (${error.code ?? 'unknown'})`);
    if (!data) return null;
    const row = data as unknown as {
      id: string; apple_user_id: string | null; email: string | null; token_version?: number; first_name?: string | null; access?: string;
    };
    return {
      id: row.id,
      appleUserId: row.apple_user_id ?? undefined,
      email: row.email ?? undefined,
      ...(typeof row.token_version === 'number' ? { tokenVersion: row.token_version } : {}),
      ...(typeof row.first_name === 'string' ? { firstName: row.first_name } : {}),
      // An unknown value is the strictest state, never a way in.
      ...(typeof row.access === 'string' ? { access: (ACCESS_STATES as readonly string[]).includes(row.access) ? row.access as AccessState : 'suspended' } : {}),
    };
  };
}

export const supabaseUserLookup: UserLookup = userLookupWith(supabaseAdmin as unknown as UserRowsClient);

type AuthFailure = 'missing' | 'invalid' | 'no_user' | 'error' | 'invite_required' | 'suspended';

/** The old routes' bodies, unchanged, so the current app keeps reading them. */
const LEGACY_FAILURES: Record<AuthFailure, { status: number; error: string }> = {
  missing: { status: 401, error: 'Missing or invalid authorization header' },
  invalid: { status: 401, error: 'Invalid or expired token' },
  no_user: { status: 401, error: 'User not found' },
  error: { status: 500, error: 'Authentication error' },
  invite_required: { status: 403, error: 'An invite is needed' },
  suspended: { status: 403, error: 'This account is suspended' },
};

export interface AuthOptions {
  /** Contract 00's envelope (the /v2 doors) instead of the old routes' bodies. */
  envelope?: boolean;
  now?: () => number;
  /**
   * Accept the old 30-day token shape (`{ userId, appleUserId }`, from the retired /auth/signin and the
   * development-only /auth/dev/test-user). It carries no token version and no session, so signing out can't
   * end it (security sweep 15 Nov, V1): off unless the caller turns it on. createApp does, only when NODE_ENV is explicitly development or test
   * (config.server.devOnlyAllowed), so only the 15-minute access token works in production.
   */
  oldTokens?: boolean;
  /**
   * The old routes' invite gate (V1): a waitlisted person gets 403 "An invite is needed" and a suspended one
   * 403 "This account is suspended", the same states the /v2 doors refuse (doors/door.ts). The /v2
   * middleware leaves this to each door, since some doors are open to the waitlisted.
   */
  memberGate?: boolean;
}

/**
 * Authenticates from `Authorization: Bearer <jwt>` and sets `req.user` from the
 * token's user id, looked up with `users`.
 *
 * `envelope: true` (the `/v2` doors) answers failures in contract 00's
 * envelope (`unauthenticated` 401, `internal` 500); otherwise the old routes'
 * bodies, unchanged.
 *
 * A lookup that fails (the database is unreachable) is a 500, not a 401: a 401
 * signs the current app out, and an outage shouldn't sign everyone out.
 */
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function makeAuthMiddleware(users: UserLookup, opts: AuthOptions = {}): RequestHandler {
  const oldTokens = opts.oldTokens ?? false;
  const fail = (res: Response, failure: AuthFailure) => {
    if (opts.envelope) {
      const code = failure === 'error' ? 'internal' : failure === 'invite_required' || failure === 'suspended' ? failure : 'unauthenticated';
      sendError(res, new DoorError(code));
      return;
    }
    const { status, error } = LEGACY_FAILURES[failure];
    res.status(status).json({ success: false, error });
  };

  // Named, so the app's route list reads as it did before the factory existed.
  return async function authMiddleware(req: Request, res: Response, next: NextFunction): Promise<void> {
    const authHeader = req.headers.authorization;
    if (!authHeader || !authHeader.startsWith('Bearer ')) {
      fail(res, 'missing');
      return;
    }

    const token = authHeader.substring(7);
    const nowMs = opts.now ? opts.now() : Date.now();

    // The new 15-minute access token (BE0.4), or the old 30-day shape, which
    // old app versions keep using until X07 retires it.
    let userId: string;
    let requiredVersion: number | null = null;
    const access = verifyAccessToken(token, config.jwt.secret, nowMs);
    if (access) {
      userId = access.userId;
      requiredVersion = access.tokenVersion;
    } else {
      if (!oldTokens) {
        fail(res, 'invalid');
        return;
      }
      let payload: JWTPayload;
      try {
        payload = jwt.verify(token, config.jwt.secret, { clockTimestamp: Math.floor(nowMs / 1000) }) as JWTPayload;
      } catch {
        fail(res, 'invalid');
        return;
      }
      if (typeof payload?.userId !== 'string') {
        fail(res, 'invalid');
        return;
      }
      userId = payload.userId;
    }
    // A validly signed token whose user id isn't a UUID names no user.
    if (!UUID.test(userId)) {
      fail(res, 'invalid');
      return;
    }

    let user: AuthUser | null;
    try {
      user = await users(userId);
    } catch (error) {
      console.error('Auth middleware error:', error instanceof Error ? error.message : 'unknown');
      fail(res, 'error');
      return;
    }
    if (!user) {
      fail(res, 'no_user');
      return;
    }
    // A bumped token_version ends every access token issued before it.
    if (requiredVersion !== null && user.tokenVersion !== requiredVersion) {
      fail(res, 'invalid');
      return;
    }
    // The gate, as on the /v2 doors. No access state means migration 007 isn't applied: everyone was a member then.
    if (opts.memberGate) {
      if (user.access === 'suspended') {
        fail(res, 'suspended');
        return;
      }
      if (user.access === 'waitlisted') {
        fail(res, 'invite_required');
        return;
      }
    }

    req.user = user;
    next();
  };
}

/** The old routes' middleware, built from the real lookup; existing imports keep working. */
export const authMiddleware = makeAuthMiddleware(supabaseUserLookup);

// Generate JWT for a user
export function generateToken(user: AuthUser): string {
  const payload: Omit<JWTPayload, 'iat' | 'exp'> = {
    userId: user.id,
    appleUserId: user.appleUserId,
  };

  return jwt.sign(payload, config.jwt.secret, {
    expiresIn: config.jwt.expiresIn,
  });
}

// Create or get user from Apple Sign In (race-safe; see services/users.ts)
export async function getOrCreateUser(
  appleUserId: string,
  email?: string
): Promise<AuthUser> {
  return getOrCreateUserWith(supabaseAdmin as unknown as UsersClient, Tables.USERS, appleUserId, email);
}
