import { createRemoteJWKSet, jwtVerify, type JWTVerifyGetKey } from 'jose';
import { DoorError } from '../doors/errors.js';
import { config } from '../utils/config.js';

const googleKeys = createRemoteJWKSet(new URL('https://www.googleapis.com/oauth2/v3/certs'));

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
    // use_nonce (migration 005) forgets spent nonces after 600 seconds.
    // Require iat and reject older/future-issued tokens so cleanup cannot enable replay.
    maxTokenAge: 600,
  });
  if (!payload.sub) throw new DoorError('invalid_credentials');
  return {
    googleUserId: payload.sub,
    ...(payload.email_verified === true && typeof payload.email === 'string' ? { email: payload.email } : {}),
    ...(typeof payload.nonce === 'string' ? { nonce: payload.nonce } : {}),
    ...(typeof payload.given_name === 'string' ? { firstName: payload.given_name } : {}),
  };
}
