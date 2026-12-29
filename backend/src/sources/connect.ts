import { createHash, randomBytes } from 'node:crypto';
import { z } from 'zod';
import { DoorError } from '../doors/errors.js';
import { buildOAuthAuthorizationUrl, getOAuthProvider } from '../services/oauth-providers.js';
import { config } from '../utils/config.js';
import type { OAuthStateStore } from './oauth-state-store.js';

const GOOGLE_ACCOUNT_SOURCES = ['google_calendar', 'google_docs'] as const;
/**
 * The other account sources the door can offer. Each is OFF until its env NAME is `true` (read at call
 * time) and the provider has credentials; an id that is off, unconfigured, unknown or not oauth_api is
 * simply not offered (`not_found`, no oracle).
 * For one person ahead of everyone (e.g. Gmail for a single tester while Google verification is pending),
 * NAME_USERS lists user ids, comma-separated: the source is offered to those ids only, with NAME unset.
 */
export const OFFERED_ACCOUNT_SOURCES: Record<string, { enabledBy: string }> = {
  spotify: { enabledBy: 'SOURCE_CONNECT_SPOTIFY' },
  reddit: { enabledBy: 'SOURCE_CONNECT_REDDIT' },
  youtube: { enabledBy: 'SOURCE_CONNECT_YOUTUBE' },
  tiktok: { enabledBy: 'SOURCE_CONNECT_TIKTOK' },
  x: { enabledBy: 'SOURCE_CONNECT_X' },
  linkedin: { enabledBy: 'SOURCE_CONNECT_LINKEDIN' },
  gmail: { enabledBy: 'SOURCE_CONNECT_GMAIL' },
};

/** Whether NAME_USERS lists this user id (exact match on a trimmed, comma-separated list). */
export function listedFor(name: string, userId: string | undefined, env: NodeJS.ProcessEnv = process.env): boolean {
  if (!userId) return false;
  return (env[`${name}_USERS`] ?? '').split(',').map((part) => part.trim()).filter(Boolean).includes(userId);
}

export function connectable(id: string, userId?: string): boolean {
  if (GOOGLE_ACCOUNT_SOURCES.some((source) => source === id)) return true;
  const offered = Object.hasOwn(OFFERED_ACCOUNT_SOURCES, id) ? OFFERED_ACCOUNT_SOURCES[id] : undefined;
  if (!offered || (process.env[offered.enabledBy] !== 'true' && !listedFor(offered.enabledBy, userId))) return false;
  try {
    getOAuthProvider(id);
    return true;
  } catch {
    return false;
  }
}
export const SourceConnectResponse = z.object({
  mode: z.literal('browser'),
  authorizationUrl: z.string().url(),
}).strict();

export async function connectSource(id: string, userId: string, now: number, store?: OAuthStateStore) {
  if (!connectable(id, userId)) throw new DoorError('not_found');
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
