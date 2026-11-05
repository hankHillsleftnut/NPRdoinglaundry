import { createRemoteJWKSet, jwtVerify, type JWTVerifyGetKey } from 'jose';
import { DoorError } from '../doors/errors.js';
import { config } from '../utils/config.js';

// Allow a slow cold fetch while leaving 5 s of the sign-in budget for the nonce RPC.
const googleKeys = createRemoteJWKSet(new URL('https://www.googleapis.com/oauth2/v3/certs'), { timeoutDuration: 10_000 });

const GOOGLE_CLOCK_TOLERANCE_SECONDS = 10;
const GOOGLE_MAX_TOKEN_AGE_SECONDS = 540;
export const GOOGLE_SIGN_IN_MAX_DURATION_MS = 15_000;

// use_nonce remembers a spent nonce for 600 s from request start (migration 005).
// Age + 2 * skew + 2 * request duration + 1 s of jose rounding is at most
// 540 + 20 + 30 + 1 = 591 s < 600 s, including verification and nonce RPC latency.
// The Google route bounds duration through nonce consumption, on both attempts.

export interface GoogleSignIn {
  googleUserId: string;
  email?: string;
  nonce?: string;
  firstName?: string;
}

/** Network/key-service failures propagate as 5xx; the route classifies jose's rejected tokens. */
export async function verifyGoogleSignIn(idToken: string, keys: JWTVerifyGetKey = googleKeys): Promise<GoogleSignIn> {
  const audience = config.google.signInClientIds;
  // Safe dark until the founder configures the separate sign-in clients.
  if (audience.length === 0) throw new DoorError('invalid_credentials');
  const { payload } = await jwtVerify(idToken, keys, {
    issuer: ['https://accounts.google.com', 'accounts.google.com'],
    audience,
    algorithms: ['RS256'],
    requiredClaims: ['sub', 'exp'],
    clockTolerance: GOOGLE_CLOCK_TOLERANCE_SECONDS,
    maxTokenAge: GOOGLE_MAX_TOKEN_AGE_SECONDS,
  });
  if (!payload.sub) throw new DoorError('invalid_credentials');
  return {
    googleUserId: payload.sub,
    ...(payload.email_verified === true && typeof payload.email === 'string' ? { email: payload.email } : {}),
    ...(typeof payload.nonce === 'string' ? { nonce: payload.nonce } : {}),
    ...(typeof payload.given_name === 'string' ? { firstName: payload.given_name } : {}),
  };
}
