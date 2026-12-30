import dotenv from 'dotenv';
import { inviteCodeLength, memberInvitesPerPerson } from '../invites/codes.js';

// DOTENV_CONFIG_PATH names the env file to read instead of `.env`. Local staging
// sets it (in .env.staging), and that file then wins over the shell: a variable
// missing there is never filled in from the `.env` beside it, and a production
// value exported in the shell never reaches a staging run. Without it (Render,
// plain `npm run dev`), `.env` is read as before and never overrides.
// Tests never read an env file: tests/support/env.ts sets every value they use.
const envFile = process.env.DOTENV_CONFIG_PATH;
if (process.env.NODE_ENV !== 'test') dotenv.config(envFile ? { path: envFile, override: true } : undefined);

function requireEnv(key: string): string {
  const value = process.env[key];
  if (!value) {
    throw new Error(`Missing required environment variable: ${key}`);
  }
  return value;
}

/** B.test-signin: the configured secret, or null (off) when unset or too short to be a real secret. */
export function testSignInSecret(value: string | undefined): string | null {
  return value !== undefined && value.length >= 32 ? value : null;
}

/**
 * B.test-signin: which test accounts the door may open (`TEST_SIGNIN_KEYS`, comma-separated). Malformed and
 * repeated names are dropped and at most 20 are kept; with nothing usable it is the five default names, never
 * "any". Written out here (not imported) so this file stays free of imports from the rest of the server.
 */
export function testSignInKeys(value: string | undefined): string[] {
  const named = [...new Set((value ?? '').split(',').map((key) => key.trim()).filter((key) => /^[a-z0-9-]{1,32}$/.test(key)))].slice(0, 20);
  return named.length ? named : ['agent', 'fresh', 'day-one', 'month', 'new-user'];
}

function optionalEnv(key: string, defaultValue: string): string {
  return process.env[key] ?? defaultValue;
}

/**
 * Whether development-only doors may open: the old 30-day token shape and POST /auth/dev/test-user (security
 * sweep 15 Nov, V1 review L4). Fails closed: only an explicit NODE_ENV of development or test opens them, and
 * never when RETROSPECT_ENV says production. A missing or misspelt NODE_ENV counts as production here.
 */
export function allowsDevOnly(env: Record<string, string | undefined>): boolean {
  const nodeEnv = env.NODE_ENV?.trim().toLowerCase();
  return (nodeEnv === 'development' || nodeEnv === 'test') && env.RETROSPECT_ENV?.trim().toLowerCase() !== 'production';
}

/** On only when real purchases can be checked: asking for money we could not confirm would take it and unlock nothing. */
export function paywallRequired(env: Record<string, string | undefined>, warn: (line: string) => void = console.warn): boolean {
  if (env.PAYWALL_ENABLED !== 'true') return false;
  if (/^\d{1,15}$/.test(env.INVITE_APP_STORE_ID ?? '')) return true;
  warn('[paywall] PAYWALL_ENABLED is true but INVITE_APP_STORE_ID is not the app\'s App Store number: the paywall stays off.');
  return false;
}

export const config = {
  // Supabase
  supabase: {
    url: requireEnv('SUPABASE_URL'),
    serviceKey: requireEnv('SUPABASE_SERVICE_KEY'),
    anonKey: requireEnv('SUPABASE_ANON_KEY'),
  },

  // Anthropic (Claude) — used for all intelligence tasks
  anthropic: {
    apiKey: requireEnv('ANTHROPIC_API_KEY'),
    model: 'claude-sonnet-4-20250514',
  },

  // OpenAI — used ONLY for embeddings
  openai: {
    apiKey: requireEnv('OPENAI_API_KEY'),
    embeddingModel: 'text-embedding-3-large',
  },

  // Perplexity (Sonar Pro) — used for research enrichment in podcast generation
  perplexity: {
    apiKey: optionalEnv('PERPLEXITY_API_KEY', ''),
    model: 'sonar-pro',
  },

  // ElevenLabs — text-to-speech for podcast audio (v3: most expressive, native audio tags)
  elevenlabs: {
    apiKey: optionalEnv('ELEVENLABS_API_KEY', ''),
    voiceId: optionalEnv('ELEVENLABS_VOICE_ID', 'pNInz6obpgDQGcFmaJgB'), // Default: Adam
    model: 'eleven_v3',
    maxCharsPerRequest: 4800, // v3 limit is 5,000; leave buffer for safety
  },

  // Retro's own voice for short spoken lines (F338: onboarding's questions and reflections), POST /v2/voice/speak.
  // The key is ELEVENLABS_API_KEY above. The voice comes from the environment only: RETRO_VOICE_ID, else
  // ELEVENLABS_VOICE_ID; with neither set there is no voice (the app shows the words silently). Never a default in code.
  voice: {
    voiceId: optionalEnv('RETRO_VOICE_ID', '').trim() || optionalEnv('ELEVENLABS_VOICE_ID', '').trim(),
    model: optionalEnv('RETRO_VOICE_MODEL', '').trim() || 'eleven_flash_v2_5',
  },

  // JWT
  jwt: {
    secret: requireEnv('JWT_SECRET'),
    expiresIn: '30d',
  },

  // Google Sign In: separate public audience ids from the connect OAuth client.
  google: {
    signInClientIds: optionalEnv('GOOGLE_SIGNIN_CLIENT_IDS', '').split(',').map((id) => id.trim()).filter(Boolean),
  },

  // Apple Sign In
  apple: {
    clientId: optionalEnv('APPLE_CLIENT_ID', 'com.shauryanarang.Retrospect'),
    teamId: optionalEnv('APPLE_TEAM_ID', ''),
    keyId: optionalEnv('APPLE_KEY_ID', ''),
    privateKey: optionalEnv('APPLE_PRIVATE_KEY', ''),
    // BE0.5: keep Apple's refresh token at sign-in so account deletion can
    // revoke it. Off by default: with it off nothing calls Apple. On, the
    // server refuses to start without the key above and TOKEN_ENCRYPTION_KEY
    // (32 bytes, base64), which seals the stored token. Founder sets both.
    revokeEnabled: optionalEnv('APPLE_REVOKE_ENABLED', 'false') === 'true',
    tokenEncryptionKey: process.env.TOKEN_ENCRYPTION_KEY || null,
  },

  // Invites (BE0.12). INVITE_CODE_KEY seals unused codes so "your invites" can
  // show a link again; without it, nothing can issue an invite (redeem and the
  // admin's approve answer 500) while everything else works. Founder sets it.
  // The paywall (contract 01 §8). Everything here is public: the shared secret Apple's old receipts needed is not used.
  appStore: {
    /** The app's number in App Store Connect; without it only sandbox purchases can be checked. */
    appAppleId: /^\d{1,15}$/.test(process.env.INVITE_APP_STORE_ID ?? '') ? Number(process.env.INVITE_APP_STORE_ID) : null,
    productIds: optionalEnv('APP_STORE_PRODUCT_IDS', 'retro.monthly,retro.yearly').split(',').map((p) => p.trim()).filter(Boolean),
    /** App Review and TestFlight buy in the sandbox against this server; "false" refuses them. */
    sandbox: optionalEnv('APP_STORE_SANDBOX', 'true') !== 'false',
    /** Off until the subscriptions exist in App Store Connect: the app then shows no paywall. */
    paywallRequired: paywallRequired(process.env),
  },
  invites: {
    codeKey: process.env.INVITE_CODE_KEY || null,
    baseUrl: optionalEnv('INVITE_BASE_URL', 'https://retrospect-api.onrender.com'),
    /** The link page's "join the beta" step (the TestFlight public link, later the App Store); plain words when unset. */
    appUrl: process.env.INVITE_APP_URL || null,
    /** The App Store id (digits) for the link page's Smart App Banner; unset until the App Store release. */
    appStoreId: process.env.INVITE_APP_STORE_ID || null,
    /**
     * How long NEW codes are: 13, or 8 when INVITE_CODE_LENGTH is exactly "8" (change 51).
     * Both lengths are always accepted. The founder sets 8 only after the app that can
     * type an 8-character code is on every tester's phone; setting it back to 13 is safe.
     */
    codeLength: inviteCodeLength(process.env.INVITE_CODE_LENGTH),
    /** Codes minted for a person when they are let in; 3 by default (F262), 0 turns referrals off. */
    perPerson: memberInvitesPerPerson(process.env.MEMBER_INVITES_PER_PERSON),
  },

  // Briefs (BE1.3). DAILY_BRIEF_UTC_TIME ("HH:MM") is when the agent's daily
  // brief cron runs, set only where briefs run (local staging: 08:00) and unset
  // in production (D10: no production briefs), so `nextAt` is null there.
  // BE6.1a replaces it with each person's own time.
  briefs: {
    runTimeUtc: /^\d{2}:\d{2}$/.test(process.env.DAILY_BRIEF_UTC_TIME ?? '') ? process.env.DAILY_BRIEF_UTC_TIME! : null,
  },

  // Admin
  // J.titles: a new entry is given a short title by the brain (POST /titles) and it is stored by
  // migration 042's entry_set_title. Off by default: turn it on only after 042 is applied and the
  // brain with /titles is deployed; until then nothing is asked and nothing is spent.
  journal: {
    titlesEnabled: optionalEnv('JOURNAL_TITLES_ENABLED', 'false') === 'true',
    // Change 36: a new thread on a clear change of topic (an embedding gate, then one small-model check).
    // Off until the eval passes its bar on the production models (scripts/eval-thread-breaks.ts);
    // the gap and first-thread rules run either way.
    topicBreaksEnabled: optionalEnv('THREAD_TOPIC_BREAKS', 'false') === 'true',
    // The embedding distance below which no model is asked. Model-specific: set from the eval's result.
    topicBreakGate: Number(optionalEnv('THREAD_TOPIC_BREAK_GATE', '0.45')),
    // The brain's per-person daily cap (retrospect-agent spend-guard, same env name and default): the topic check spends under it.
    spendCapUsd: Number(optionalEnv('USER_DAILY_SPEND_CAP_USD', '15')),
  },

  admin: {
    // No default: without ADMIN_SECRET the admin routes are not mounted.
    secret: process.env.ADMIN_SECRET || null,
  },

  // B.test-signin: POST /v2/auth/test exists only when this is set (32+ characters). Unset by default,
  // everywhere. It signs in `dev-test-user:` accounts only (sessions/test-signin.ts).
  testSignIn: {
    secret: testSignInSecret(process.env.TEST_SIGNIN_SECRET),
    keys: testSignInKeys(process.env.TEST_SIGNIN_KEYS),
  },

  // Agent service — the only execution path for ingestion and podcast generation.
  agent: {
    serviceUrl: requireEnv('AGENT_SERVICE_URL'),
    internalSecret: requireEnv('INTERNAL_API_SECRET'),
  },
  integrations: {
    oauthCallbackBaseUrl: optionalEnv('INTEGRATION_OAUTH_CALLBACK_BASE_URL', 'https://retrospect-api.onrender.com'),
    appRedirectUrl: optionalEnv('INTEGRATION_APP_REDIRECT_URL', 'retrospect://integration-connected'),
    googleClientId: optionalEnv('GOOGLE_OAUTH_CLIENT_ID', ''),
    googleClientSecret: optionalEnv('GOOGLE_OAUTH_CLIENT_SECRET', ''),
    spotifyClientId: optionalEnv('SPOTIFY_CLIENT_ID', ''),
    spotifyClientSecret: optionalEnv('SPOTIFY_CLIENT_SECRET', ''),
    redditClientId: optionalEnv('REDDIT_CLIENT_ID', ''),
    redditClientSecret: optionalEnv('REDDIT_CLIENT_SECRET', ''),
    pinterestClientId: optionalEnv('PINTEREST_CLIENT_ID', ''),
    pinterestClientSecret: optionalEnv('PINTEREST_CLIENT_SECRET', ''),
    tiktokClientKey: optionalEnv('TIKTOK_CLIENT_KEY', ''),
    tiktokClientSecret: optionalEnv('TIKTOK_CLIENT_SECRET', ''),
    linkedinClientId: optionalEnv('LINKEDIN_CLIENT_ID', ''),
    linkedinClientSecret: optionalEnv('LINKEDIN_CLIENT_SECRET', ''),
    xClientId: optionalEnv('X_CLIENT_ID', ''),
    xClientSecret: optionalEnv('X_CLIENT_SECRET', ''),
  },

  // Server
  server: {
    port: parseInt(optionalEnv('PORT', '3000'), 10),
    nodeEnv: optionalEnv('NODE_ENV', 'development'),
    isProduction: optionalEnv('NODE_ENV', 'development') === 'production',
    /** Development-only doors may open (fails closed; see allowsDevOnly). */
    devOnlyAllowed: allowsDevOnly(process.env),
  },

  // The app's version floor and where this server runs (BE0.10, contract 00 §5).
  // MIN_APP_VERSION reads like "1.0 (40)"; a build below it is told to update.
  // LATEST_APP_VERSION is the floor when unset. REQUIRE_APP_VERSION=true makes
  // a missing X-App-Version header a refusal (off until every client sends one).
  // RETROSPECT_ENV is production | staging; anything else is local.
  app: {
    minVersion: optionalEnv('MIN_APP_VERSION', '1.0 (1)'),
    latestVersion: process.env.LATEST_APP_VERSION || optionalEnv('MIN_APP_VERSION', '1.0 (1)'),
    requireVersion: optionalEnv('REQUIRE_APP_VERSION', 'false') === 'true',
    retrospectEnv: process.env.RETROSPECT_ENV,
  },

  // Rate Limiting
  rateLimit: {
    windowMs: parseInt(optionalEnv('RATE_LIMIT_WINDOW_MS', '900000'), 10),
    maxRequests: parseInt(optionalEnv('RATE_LIMIT_MAX_REQUESTS', '100'), 10),
  },

  // Pattern Detection Thresholds
  patterns: {
    minInsightsForCorrelation: 5,
    minConfidenceThreshold: 0.6,
    similarityThreshold: 0.7,
    connectionStrengthThreshold: 0.5,
  },

  // Embedding Configuration
  embeddings: {
    dimensions: 3072,
    batchSize: 100,
  },
} as const;

export type Config = typeof config;
