import { createHash, randomBytes } from 'node:crypto';
import { z } from 'zod';
import { DoorError } from '../doors/errors.js';
import { buildOAuthAuthorizationUrl, getOAuthProvider } from '../services/oauth-providers.js';
import { config } from '../utils/config.js';
import type { OAuthStateStore } from './oauth-state-store.js';

export const CONNECTABLE_ACCOUNT_SOURCES = ['google_calendar', 'google_docs'] as const;
export const SourceConnectResponse = z.object({
  mode: z.literal('browser'),
  authorizationUrl: z.string().url(),
}).strict();

export async function connectSource(id: string, userId: string, now: number, store?: OAuthStateStore) {
  if (!CONNECTABLE_ACCOUNT_SOURCES.some((source) => source === id)) throw new DoorError('not_found');
  if (!store) throw new DoorError('internal');
  let provider;
  try {
    provider = getOAuthProvider(id);
  } catch {
    throw new DoorError('upstream_unavailable');
  }
  const state = randomBytes(32).toString('base64url');
  const verifier = randomBytes(64).toString('base64url');
  const challenge = createHash('sha256').update(verifier).digest('base64url');
  const redirectUri = `${config.integrations.oauthCallbackBaseUrl.replace(/\/+$/, '')}/integrations/${provider.id}/connect/callback`;
  const url = buildOAuthAuthorizationUrl(provider, { redirectUri, state, codeChallenge: challenge });
  await store.save({
    user_id: userId,
    provider_id: provider.id,
    state_hash: createHash('sha256').update(state).digest('hex'),
    code_verifier: verifier,
    redirect_uri: redirectUri,
    expires_at: new Date(now + 10 * 60_000).toISOString(),
  });
  return SourceConnectResponse.parse({ mode: 'browser', authorizationUrl: url.toString() });
}
