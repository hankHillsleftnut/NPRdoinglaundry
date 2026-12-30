import express, { type Router } from 'express';
import cors from 'cors';
import helmet from 'helmet';
import path from 'path';
import { captureException } from './services/telemetry.js';
import { config } from './utils/config.js';
import { makeAuthMiddleware, type UserLookup } from './middleware/auth.js';
import { authRouter, retiredRoute } from './routes/auth.js';
import { contentRouter } from './routes/content.js';
import { goalsRouter } from './routes/goals.js';
import { mountAdmin } from './routes/admin-mount.js';
import { createSitePagesRouter } from './site/pages.js';
import { profileRouter } from './routes/profile.js';
import { integrationOauthCallbackRouter, integrationsRouter } from './routes/integrations.js';
import { graphRouter } from './routes/graph.js';
import { globalLimiter, trustRenderProxy } from './server-settings.js';
import type { AgentDoorClient } from './doors/agent.js';
import { createDoorKit, type DoorFactory } from './doors/door.js';
import { createMetaRouter } from './doors/meta.js';
import { environmentOf, type AppVersions } from './doors/versions.js';
import { readBuildInfo, type BuildInfo } from './doors/build-info.js';
import { createBrainStamp, type BrainStamp } from './doors/brain-stamp.js';
import { v2ErrorHandler } from './doors/errors.js';
import { MemoryLimiter, type Limiter } from './doors/limits.js';
import { createV2Router, MAX_REPORT_BYTES, type V2RouterDeps } from './doors/router.js';
import type { DiagnosticsStore } from './diagnostics/store.js';
import type { AccessStore } from './access/store.js';
import type { InviteStore } from './invites/store.js';
import { supabaseShareStore, type ShareStore, type ShareDbClient } from './shares/store.js';
import type { EntryStore } from './entries/store.js';
import { makeStartTitle } from './entries/title.js';
import { handOffToAgent } from './services/agent-handoff.js';
import { createPublicInviteRouter } from './invites/public.js';
import { MemoryInviteAttempts, type InviteAttempts } from './invites/attempts.js';
import type { CodeLength } from './invites/codes.js';
import { supabaseBriefStore, type BriefDbClient, type BriefStore } from './briefs/store.js';
import { supabaseSignAudio, type SignAudio } from './briefs/audio.js';
import { supabaseGuessStore, type GuessStore } from './guesses/store.js';
import { supabaseGoalStore, type GoalStore, type GoalDbClient } from './goals/store.js';
import { log, type DoorLogLine } from './utils/log.js';
import { supabaseAdmin } from './utils/supabase.js';
import { createSessionRouter, type SessionRouteDeps } from './sessions/routes.js';
import { verifyAppleSignIn, type AppleSignIn } from './services/apple-auth.js';
import { verifyGoogleSignIn, type GoogleSignIn } from './services/google-auth.js';
import { findOrCreateAppleAccount, findOrCreateGoogleAccount, type UsersClient } from './services/users.js';
import { supabaseSessionStore, type RpcClient, type SessionStore } from './sessions/store.js';
import { createAppleTokenKeeper, type AppleTokenDb, type KeepAppleToken } from './services/apple-tokens.js';
import type { AccountDeletion } from './account/deletion.js';
import type { AccessRpcClient } from './access/store.js';
import { supabaseDeletionLookup } from './account/store.js';
import { supabaseAccountSummary, type AccountSummaryDbClient, type AccountSummary } from './account/summary.js';
import { supabaseFeedbackStore, type FeedbackStore } from './podcasts/feedback.js';
import { supabasePodcastStore, type PodcastDbClient, type PodcastStore } from './podcasts/store.js';
import { supabaseOnboardingStore, type OnboardingDbClient, type OnboardingStore } from './onboarding/store.js';
import { supabaseImportStore, supabaseSignUpload, type ImportStore, type SignUpload, type ImportDbClient } from './imports/store.js';
import { supabaseSourceStore, type SourceDbClient, type SourceStore } from './sources/store.js';
import { supabaseOAuthStateStore, type OAuthStateDbClient, type OAuthStateStore } from './sources/oauth-state-store.js';
import { supabaseCorrectionStore, type CorrectionStore } from './corrections/store.js';
import { supabaseEntitlementStore, type EntitlementStore } from './entitlement/store.js';
import { appleMessageReader, createAppStoreNotificationsRouter, type MessageReader } from './entitlement/notifications.js';
import { createAppStoreReader, transactionVerifier, type AppStoreSettings, type TransactionVerifier } from './entitlement/verify.js';
import { supabaseDeviceStore, type DeviceStore } from './devices/store.js';
import { supabaseNotificationPreferenceStore, type NotificationPreferenceStore } from './notifications/store.js';
import { supabaseYouStore, type YouStore } from './you/store.js';
import { supabaseConversationStore, type ConversationDbClient, type ConversationStore } from './conversation/store.js';
import { supabaseThreadStore, type ThreadDbClient, type ThreadStore } from './threads/store.js';
import { BREAK_RULES, type BreakModels } from './threads/breaks.js';
import { supabaseSpendGate, type LedgerDbClient, type SpendGate } from './threads/spend.js';
import { providerBreakModels } from './threads/break-models.js';
import Anthropic from '@anthropic-ai/sdk';
import OpenAI from 'openai';
import { providerReflectModel, type ReflectModel } from './onboarding/reflect.js';
import { elevenLabsLineVoice, MemoryLineCache, type LineVoice } from './voice/lines.js';
import { lineSpeaker, type VoiceDoorDeps } from './voice/doors.js';

/**
 * What the app needs from outside, passed in so tests can build it with a
 * fake agent, an in-memory user table, a fresh limiter and a fixed clock
 * (tests/support/harness.ts). server.ts passes the real ones.
 */
export interface AppDeps {
  sources?: SourceStore;
  oauthStates?: OAuthStateStore;
  imports?: ImportStore;
  signUpload?: SignUpload;
  agent: AgentDoorClient;
  /** The one per-user limiter every limited route shares; built here unless a test passes its own. */
  limiter?: Limiter;
  now: () => number;
  users: UserLookup;
  log?: { door(line: DoorLogLine): void };
  /**
   * Accept the old 30-day token shape, which signing out can't end (security sweep 15 Nov, V1). On only when
   * NODE_ENV is explicitly development or test (config.server.devOnlyAllowed), for /auth/dev/test-user.
   */
  oldTokens?: boolean;
  /** Where sessions live; the database functions of migration 005 by default. */
  sessions?: SessionStore;
  /** B.test-signin: the test sign-in's secret and account list, or null for off; from TEST_SIGNIN_SECRET and TEST_SIGNIN_KEYS by default. */
  testSignIn?: SessionRouteDeps['testSignIn'] | null;
  /** Verifies Apple identity tokens; Apple's keys by default (tests pass a fake). */
  verifyApple?: (identityToken: string) => Promise<AppleSignIn>;
  verifyGoogle?: (idToken: string) => Promise<GoogleSignIn>;
  /** Finds or creates accounts; the users table by default. */
  accounts?: Pick<SessionRouteDeps['accounts'], 'findOrCreateApple'> & Partial<Pick<SessionRouteDeps['accounts'], 'findOrCreateGoogle'>>;
  /** Builds the /v2 router from the door kit; the real one by default. */
  v2Router?: (door: DoorFactory, routerDeps: V2RouterDeps) => Router;
  /** Diagnostics reports (DG.1): server.ts passes the database and the private bucket; tests pass memory. */
  diagnostics: DiagnosticsStore;
  /** Access and the waitlist (BE0.12): server.ts passes migration 007's functions; tests pass PGlite or memory. */
  access: AccessStore;
  /** Invites (BE0.12): as above. */
  invites: InviteStore;
  /** The one count of wrong invite codes every invite door shares (change 51); built here unless a test passes its own. */
  inviteAttempts?: InviteAttempts;
  /** Codes a person gets to pass on when let in; MEMBER_INVITES_PER_PERSON by default (3, F262; 0 turns referrals off). */
  memberInvitesPerPerson?: number;
  /** How long new invite codes are; INVITE_CODE_LENGTH by default (tests pass 8). */
  inviteCodeLength?: CodeLength;
  /** Briefs (BE1.3): the agent's daily_briefs and the switch, in the shared database by default; tests pass PGlite. */
  briefs?: BriefStore;
  /** Signs a link to a brief's audio (BE1.3b); Supabase Storage by default, tests pass a fake. */
  signAudio?: SignAudio;
  /** Guesses (BE1.4): ownership and status from the agent's hypotheses rows; tests pass PGlite. */
  guesses?: GuessStore;
  goals?: GoalStore;
  /** Journal entries (BE1.1): migration 022's functions; tests pass PGlite. */
  entries: EntryStore;
  shares?: ShareStore;
  /** Starts the brain's read of a stored entry after the response; the agent's /ingest/run by default (tests record calls). */
  startIngest?: (userId: string, rawContentId: string) => void;
  /** Starts a new entry's short title after the response (J.titles); the brain's /titles when JOURNAL_TITLES_ENABLED, else nothing. Tests pass a recorder. */
  startTitle?: (userId: string, entryId: string, text: string) => void;
  /** The version floor, the newest version and the environment (BE0.10); from config by default. */
  versions?: AppVersions;
  /** Which commit runs and when it was built (BE.meta-sha); RENDER_GIT_COMMIT or dist/build-info.json by default. */
  build?: BuildInfo;
  /** The brain's commit stamp read from its /health (BE.meta-sha); over `agent`, cached a minute, by default. */
  brain?: BrainStamp;
  /**
   * Keeps Apple's refresh token at sign-in (BE0.5); from config by default,
   * which is none while APPLE_REVOKE_ENABLED is off. Tests pass one with a fake Apple.
   */
  keepAppleToken?: KeepAppleToken;
  /**
   * Account deletion (BE0.7): server.ts builds it over migration 028 and starts
   * its sweeper; tests pass one on PGlite or fakes. Without it DELETE /v2/account
   * answers `internal`.
   */
  account?: AccountDeletion;
  /** Whether a person has an account deletion on record (migration 044), for the refresh door's `account_deleted`. */
  deletionLookup?: { exists(userId: string): Promise<boolean> };
  /** Account summary (BE.account.get): read-only users and deletion preparation by default. */
  accountSummary?: AccountSummary;
  /** Episodes for the podcasts library (BE3.x.lib): podcast_episodes in the shared database by default; tests pass PGlite. */
  podcasts?: PodcastStore;
  /** Thumbs and a note on an episode (BE.episode-feedback): the give_episode_feedback function by default; tests pass PGlite. */
  episodeFeedback?: FeedbackStore;
  /** First run's answers and complete (BE2.2b.min): raw_content and users in the shared database by default; tests pass PGlite. */
  onboarding?: OnboardingStore;
  /** "Not right" (BE1.7): the claims a correction names, from the brain's assertions, question_answers and behavior_patterns; tests pass memory or PGlite. */
  corrections?: CorrectionStore;
  /** Push tokens (BE.devices): migration 030's functions; tests pass PGlite. */
  devices?: DeviceStore;
  /** Who has paid (migration 050), how a purchase is checked, and whether the paywall is on; tests pass PGlite and their own check. */
  entitlement?: EntitlementStore;
  verifyTransaction?: TransactionVerifier;
  paywallRequired?: boolean;
  /** Reads and checks Apple's own messages; Apple's library by default. */
  readAppleMessage?: MessageReader;
  /** Notification switches (change 52): migration 046's functions; tests pass PGlite. */
  notificationPreferences?: NotificationPreferenceStore;
  /** The You tab's reads from the shared database (BE5.source owners, BE5.ask content types); tests pass a fake. */
  you?: YouStore;
  /** Writing to Retro, once per clientTurnId (BE.conversation; migration 031): the shared database by default; tests pass PGlite. */
  conversation?: ConversationStore;
  /** Journal threads (changes 6 and 36; migration 041): the shared database by default; tests pass PGlite. */
  threads?: ThreadStore;
  /** Topic-break models; null turns topic breaks off. Default: config.journal.topicBreaksEnabled. */
  breakModels?: BreakModels | null;
  /** The topic check's spend cap and ledger (the brain's spend_ledger by default); tests pass a fake. */
  threadSpend?: SpendGate;
  /** Writes onboarding's reflections (F340); null: neutral lines only. Default: the small Claude model, never under test. */
  reflectModel?: ReflectModel | null;
  /** Retro's voice for short lines (F338); null: no voice. Default: ElevenLabs from the environment, never under test. */
  lineVoice?: LineVoice | null;
}

/**
 * Builds the Express app with every mount, in the order they always had.
 * Importing this file opens no port and needs no live service; server.ts listens.
 */
export function createApp(deps: AppDeps): express.Express {
  const app = express();
  const oldTokens = deps.oldTokens ?? config.server.devOnlyAllowed;
  // The old routes' sign-in: the same invite gate as the /v2 doors, and (in production) only the 15-minute
  // access token, which signing out ends with its session (security sweep 15 Nov, V1).
  const legacyAuth = makeAuthMiddleware(deps.users, { now: deps.now, oldTokens, memberGate: true });
  const limiter = deps.limiter ?? new MemoryLimiter();
  const inviteAttempts = deps.inviteAttempts ?? new MemoryInviteAttempts();
  const inviteCodeLength = deps.inviteCodeLength ?? config.invites.codeLength;
  const { diagnostics } = deps;
  trustRenderProxy(app);

  // Security middleware — relax CSP for the admin dashboard's inline scripts
  app.use(helmet({
    contentSecurityPolicy: {
      directives: {
        defaultSrc: ["'self'"],
        scriptSrc: ["'self'", "'unsafe-inline'"],
        scriptSrcAttr: ["'unsafe-inline'"],
        styleSrc: ["'self'", "'unsafe-inline'"],
        imgSrc: ["'self'", "data:"],
        connectSrc: ["'self'"],
      },
    },
  }));
  app.use(cors());
  // Diagnostics reports have their own cap (2 MB, after gzip), parsed before the general 10 MB one.
  app.use('/v2/diagnostics', express.json({ limit: MAX_REPORT_BYTES }));
  app.use(express.json({ limit: '10mb' }));

  // Rate limiting by IP, except /health and /v2 (doors limit per user)
  app.use(globalLimiter({ windowMs: config.rateLimit.windowMs, max: config.rateLimit.maxRequests }));

  // The admin dashboard's files (public/ is copied alongside dist/ during build);
  // served only when admin is mounted, below.
  const publicDir = path.join(__dirname, 'public');

  // Health check endpoint (no auth)
  app.get('/health', (_req, res) => {
    res.json({ status: 'ok', timestamp: new Date().toISOString() });
  });

  // The public site pages Google's consent screen links to: home page, privacy policy, terms (no auth).
  app.use(createSitePagesRouter());

  // Invites, public: the website's waitlist, the link page, the app-link file (BE0.12).
  app.use(createPublicInviteRouter({
    invites: deps.invites,
    limiter,
    attempts: inviteAttempts,
    now: deps.now,
    log: deps.log ?? log,
    reportBug: (err, where) => captureException(err, { door: where }),
    appUrl: config.invites.appUrl,
    baseUrl: config.invites.baseUrl,
    appStoreId: config.invites.appStoreId,
    teamId: config.apple.teamId,
    bundleId: config.apple.clientId,
  }));

  // Apple's own messages about subscriptions: signed by Apple, no sign-in (entitlement/notifications.ts).
  const appStore: AppStoreSettings = { ...config.appStore, bundleId: config.apple.clientId };
  const appStoreReader = createAppStoreReader(appStore);
  const entitlements = deps.entitlement ?? supabaseEntitlementStore(supabaseAdmin as unknown as AccessRpcClient);
  const paywallRequired = deps.paywallRequired ?? config.appStore.paywallRequired;
  app.use(createAppStoreNotificationsRouter({
    read: deps.readAppleMessage ?? appleMessageReader(appStoreReader, appStore.productIds),
    store: entitlements,
    reportBug: (err, where) => captureException(err, { door: where }),
  }));

  // Admin routes and the dashboard (admin secret, not JWT; absent without ADMIN_SECRET)
  mountAdmin(app, {
    secret: config.admin.secret,
    publicDir,
    diagnostics,
    invites: { invites: deps.invites, now: deps.now, codeKey: config.invites.codeKey, baseUrl: config.invites.baseUrl, codeLength: inviteCodeLength },
  });

  // Auth routes (no auth middleware)
  app.use('/auth', authRouter);
  app.use('/integrations', integrationOauthCallbackRouter);

  // Protected routes
  app.use('/content', legacyAuth, contentRouter);
  app.use('/goals', legacyAuth, goalsRouter);
  // Retired (security sweep 15 Nov, V1): the old paid routes. The live app never calls them (its podcasts,
  // speech and Claude calls go through /v2 doors or run on the phone), and they skipped the /v2 doors' gate,
  // spend cap and per-door limits. 410 for any app version that still does.
  app.use('/pipeline', retiredRoute);
  app.use('/podcasts', retiredRoute);
  app.use('/profile', legacyAuth, profileRouter);
  app.use('/claude', retiredRoute);
  app.use('/speech', retiredRoute);
  app.use('/integrations', legacyAuth, integrationsRouter);
  app.use('/graph', legacyAuth, graphRouter);

  // The new app's doors (src/doors). Public /v2 routes (sign-in) are mounted before the /v2 auth.
  const versions: AppVersions = deps.versions ?? {
    minVersion: config.app.minVersion,
    latestVersion: config.app.latestVersion,
    requireVersion: config.app.requireVersion,
    environment: environmentOf(config.app.retrospectEnv, config.server.nodeEnv),
  };
  const door = createDoorKit({
    agent: deps.agent,
    limiter,
    log: deps.log ?? log,
    now: deps.now,
    ...(paywallRequired ? { subscribed: async (userId: string, now: number) => (await entitlements.current(userId, new Date(now), config.appStore.sandbox))?.active === true } : {}),
    reportBug: (err, name) => captureException(err, { door: name }),
    versions,
  });
  // GET /v2/meta (BE0.10): public, before the /v2 auth, and never behind the version floor.
  const build = deps.build ?? readBuildInfo();
  const brain = deps.brain ?? createBrainStamp({ agent: deps.agent, now: deps.now });
  app.use('/v2/meta', createMetaRouter({ versions, build, brain, limiter, now: deps.now, log: deps.log ?? log }));
  const v2Auth = makeAuthMiddleware(deps.users, { envelope: true, now: deps.now, oldTokens });
  // BE0.5: undefined while APPLE_REVOKE_ENABLED is off; with it on and a key or
  // TOKEN_ENCRYPTION_KEY missing, this throws and the server does not start.
  const keepAppleToken = deps.keepAppleToken ?? createAppleTokenKeeper({
    settings: config.apple,
    db: supabaseAdmin as unknown as AppleTokenDb,
  });
  // B.test-signin: validate both labels independently, before any environment precedence.
  // NODE_ENV uses Node's development/test/production vocabulary; RETROSPECT_ENV names local/test/staging/production.
  // Either exact production setting vetoes the door, including injected settings; typos are never normalized.
  const knownNodeEnv = ['development', 'test', 'production'].includes(config.server.nodeEnv);
  const knownRetrospectEnv = config.app.retrospectEnv === undefined
    || ['local', 'test', 'staging', 'production'].includes(config.app.retrospectEnv);
  const allowsTestSignIn = knownNodeEnv && knownRetrospectEnv
    && config.server.nodeEnv !== 'production' && config.app.retrospectEnv !== 'production';
  const testSignIn = !allowsTestSignIn ? null : deps.testSignIn !== undefined ? deps.testSignIn
    : config.testSignIn.secret ? { secret: config.testSignIn.secret, keys: config.testSignIn.keys } : null;
  // Sign-in and sessions: public (refresh) or checked inside (signout), so before the /v2 auth.
  app.use('/v2/auth', createSessionRouter({
    store: deps.sessions ?? supabaseSessionStore(supabaseAdmin as unknown as RpcClient),
    users: deps.users,
    limiter,
    now: deps.now,
    secret: config.jwt.secret,
    log: deps.log ?? log,
    auth: v2Auth,
    reportBug: (err, name) => captureException(err, { door: name }),
    verifyApple: deps.verifyApple ?? verifyAppleSignIn,
    verifyGoogle: deps.verifyGoogle ?? verifyGoogleSignIn,
    accounts: {
      findOrCreateApple: deps.accounts?.findOrCreateApple ?? ((appleUserId, profile) =>
        findOrCreateAppleAccount(supabaseAdmin as unknown as UsersClient, 'users', appleUserId, profile)),
      findOrCreateGoogle: deps.accounts?.findOrCreateGoogle ?? ((googleUserId, profile) =>
        findOrCreateGoogleAccount(supabaseAdmin as unknown as UsersClient, 'users', googleUserId, profile)),
    },
    ...(keepAppleToken ? { keepAppleToken } : {}),
    deletions: deps.deletionLookup ?? supabaseDeletionLookup(supabaseAdmin as unknown as RpcClient),
    ...(testSignIn ? { testSignIn } : {}),
  }), function authNotFound(_req, res) {
    // An absent public auth door must not fall through to the signed-in /v2 middleware.
    res.status(404).json({ success: false, error: 'Endpoint not found' });
  });
  const onboarding = deps.onboarding ?? supabaseOnboardingStore(supabaseAdmin as unknown as OnboardingDbClient);
  const startIngest = deps.startIngest ?? ((userId, rawContentId) => {
    setImmediate(() => {
      void handOffToAgent(
        (args) => deps.agent.post('/ingest/run', { userId: args.userId, rawContentIds: args.rawContentIds, daysBack: 1, notes: 'Triggered by retrospect-api POST /v2/entries' }, { timeoutMs: 10_000, retry: 'none' }),
        { userId, rawContentIds: [rawContentId] },
      );
    });
  });
  // F338: Retro's real voice. No key or no voice id in the environment: no voice, and the doors say so. One voice
  // and one cache for the voice door and for the reflect door's own audio (F371).
  const voiceDoor: VoiceDoorDeps = {
    voice: deps.lineVoice !== undefined ? deps.lineVoice
      : process.env.NODE_ENV === 'test' ? null : elevenLabsLineVoice({ apiKey: config.elevenlabs.apiKey, voiceId: config.voice.voiceId, model: config.voice.model }),
    cache: new MemoryLineCache(),
    warn: (line) => console.warn(line),
  };
  const startTitle = deps.startTitle ?? (config.journal.titlesEnabled
    ? makeStartTitle({ agent: deps.agent, entries: deps.entries, log: (line) => console.warn(line) })
    : undefined);
  app.use('/v2', v2Auth, (deps.v2Router ?? createV2Router)(door, {
    diagnostics,
    invites: {
      access: deps.access, invites: deps.invites, limiter, attempts: inviteAttempts, now: deps.now, codeKey: config.invites.codeKey, baseUrl: config.invites.baseUrl,
      codeLength: inviteCodeLength,
      // codes a person gets to pass on when let in (3 by default, F262; 0 turns referrals off)
      invitesEach: deps.memberInvitesPerPerson ?? config.invites.perPerson,
    },
    briefs: {
      briefs: deps.briefs ?? supabaseBriefStore(supabaseAdmin as unknown as BriefDbClient),
      signAudio: deps.signAudio ?? supabaseSignAudio(supabaseAdmin),
      runTimeUtc: config.briefs.runTimeUtc,
    },
    guesses: { guesses: deps.guesses ?? supabaseGuessStore(supabaseAdmin as unknown as BriefDbClient) },
    goals: { goals: deps.goals ?? supabaseGoalStore(supabaseAdmin as unknown as GoalDbClient) },
    shares: { shares: deps.shares ?? supabaseShareStore(supabaseAdmin as unknown as ShareDbClient), startIngest },
    entries: {
      entries: deps.entries,
      // Same hand-off as /content (the agent's /ingest/run, one row), through the
      // door's agent client: after the response, and never able to write the
      // row's status (agent-handoff.ts). No retry here: a row the agent didn't
      // hear about stays pending for its next sweep.
      startIngest,
      ...(startTitle ? { startTitle } : {}),
    },
    account: {
      ...(deps.account ? { deletion: deps.account } : {}),
      summary: deps.accountSummary ?? supabaseAccountSummary(supabaseAdmin as unknown as AccountSummaryDbClient, {
        // The deletion service's own answer, so the summary cannot promise what DELETE won't do;
        // the config flag only stands in when no service is wired (the flag also gates the service's tools).
        appleRevokeEnabled: deps.account?.appleRequired ?? config.apple.revokeEnabled,
      }),
    },
    podcasts: {
      podcasts: deps.podcasts ?? supabasePodcastStore(supabaseAdmin as unknown as PodcastDbClient),
      briefs: deps.briefs ?? supabaseBriefStore(supabaseAdmin as unknown as BriefDbClient),
      feedback: deps.episodeFeedback ?? supabaseFeedbackStore(supabaseAdmin as unknown as AccessRpcClient),
    },
    onboarding: {
      onboarding,
      // The composed profile goes to the brain the way an entry does (above): the
      // agent's /ingest/run, one row, after the response, never writing its status.
      // Started once per person, by complete (BE.ingest-on-complete).
      startIngest: deps.startIngest ?? ((userId, rawContentId) => {
        setImmediate(() => {
          void handOffToAgent(
            (args) => deps.agent.post('/ingest/run', { userId: args.userId, rawContentIds: args.rawContentIds, daysBack: 1, notes: 'Triggered by retrospect-api POST /v2/onboarding/complete' }, { timeoutMs: 10_000, retry: 'none' }),
            { userId, rawContentIds: [rawContentId] },
          );
        });
      }),
      // F340: the reflection is one small Claude call (the journal topic check's model). Tests pass their own or none.
      speakLine: lineSpeaker(voiceDoor),
      reflectModel: deps.reflectModel !== undefined ? deps.reflectModel
        : process.env.NODE_ENV === 'test' ? null : providerReflectModel(new Anthropic({ apiKey: config.anthropic.apiKey, maxRetries: 0 })),
    },
    voice: voiceDoor,
    imports: { imports: deps.imports ?? supabaseImportStore(supabaseAdmin as unknown as ImportDbClient, deps.signUpload ?? supabaseSignUpload(supabaseAdmin)) },
    sources: { sources: deps.sources ?? supabaseSourceStore(supabaseAdmin as unknown as SourceDbClient), oauthStates: deps.oauthStates ?? supabaseOAuthStateStore(supabaseAdmin as unknown as OAuthStateDbClient), onboarding },
    corrections: { store: deps.corrections ?? supabaseCorrectionStore(supabaseAdmin as unknown as BriefDbClient) },
    entitlement: {
      store: entitlements,
      verify: deps.verifyTransaction ?? transactionVerifier(appStore, appStoreReader),
      required: paywallRequired,
      sandbox: config.appStore.sandbox,
    },
    devices: { store: deps.devices ?? supabaseDeviceStore(supabaseAdmin as unknown as AccessRpcClient) },
    notifications: { preferences: deps.notificationPreferences ?? supabaseNotificationPreferenceStore(supabaseAdmin as unknown as AccessRpcClient) },
    you: { store: deps.you ?? supabaseYouStore(supabaseAdmin as unknown as BriefDbClient) },
    conversation: { store: deps.conversation ?? supabaseConversationStore(supabaseAdmin as unknown as ConversationDbClient), log: deps.log ?? log },
    threads: {
      threads: deps.threads ?? supabaseThreadStore(supabaseAdmin as unknown as ThreadDbClient),
      startIngest,
      breakModels: deps.breakModels !== undefined ? deps.breakModels : config.journal.topicBreaksEnabled
        ? providerBreakModels({ openai: new OpenAI({ apiKey: config.openai.apiKey }), anthropic: new Anthropic({ apiKey: config.anthropic.apiKey }) })
        : null,
      spend: deps.threadSpend ?? supabaseSpendGate(supabaseAdmin as unknown as LedgerDbClient, config.journal.spendCapUsd, (line) => console.warn(line)),
      breakRules: { ...BREAK_RULES, gate: Number.isFinite(config.journal.topicBreakGate) ? config.journal.topicBreakGate : BREAK_RULES.gate },
      log: (line) => console.warn(line),
    },
  }));
  app.use('/v2', v2ErrorHandler);

  // Error handling middleware
  app.use(
    (
      err: Error,
      _req: express.Request,
      res: express.Response,
      _next: express.NextFunction
    ) => {
      console.error('Unhandled error:', err);
      captureException(err, { path: _req.path, method: _req.method });
      res.status(500).json({
        success: false,
        error: config.server.isProduction
          ? 'Internal server error'
          : err.message,
      });
    }
  );

  // 404 handler
  app.use((_req, res) => {
    res.status(404).json({
      success: false,
      error: 'Endpoint not found',
    });
  });

  return app;
}
