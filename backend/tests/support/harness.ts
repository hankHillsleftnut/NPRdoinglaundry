/**
 * The HTTP test harness (testing.md layer 3): the real app from createApp on a
 * free port, with
 *   - an in-memory user table (signed tokens come from `asUser`),
 *   - a scripted fake agent: a local HTTP server whose handlers each test sets,
 *     reached through the real door agent client,
 *   - a fresh limiter and a clock the test controls,
 *   - the door log captured instead of written.
 * Nothing touches the network beyond 127.0.0.1, and nothing needs a real key
 * (tests/support/env.ts sets placeholders).
 */
import { createServer, type IncomingMessage, type Server, type ServerResponse } from 'node:http';
import type { AddressInfo } from 'node:net';
import { createApp, type AppDeps } from '../../src/app.js';
import { createAgentDoorClient, type AgentClientConfig } from '../../src/doors/agent.js';
import { MemoryLimiter } from '../../src/doors/limits.js';
import { createDiagnosticsStore } from '../../src/diagnostics/store.js';
import { memoryDiagnostics } from './memory-diagnostics.js';
import jwt from 'jsonwebtoken';
import type { AuthUser } from '../../src/types/index.js';
import { createLog } from '../../src/utils/log.js';

/** `'hang'` never answers (a timeout); `'drop'` closes the connection with no answer (a network failure). */
export type AgentReply = { status: number; body?: unknown } | 'hang' | 'drop';
/** Handlers keyed `METHOD /path` (path without the query). */
export type AgentRoutes = Record<string, (body: unknown, url: URL) => AgentReply | Promise<AgentReply>>;

export interface Harness {
  url: string;
  /** The Express app itself, for tests that read its mounts (the door list). */
  app: ReturnType<typeof createApp>;
  /** Adds the user if needed and returns an access token for them, issued at the harness clock (valid 30 days). */
  asUser(id: string): string;
  request(method: string, path: string, body?: unknown, headers?: Record<string, string>): Promise<{
    status: number; headers: Headers; body: unknown;
  }>;
  /** Replace the fake agent's handlers. */
  setAgent(routes: AgentRoutes): void;
  /** Every request the fake agent received. */
  agentCalls: { method: string; path: string; body: unknown }[];
  clock: { now: number };
  limiter: MemoryLimiter;
  logLines: string[];
  users: Map<string, AuthUser>;
  close(): Promise<void>;
}

async function listen(server: Server): Promise<string> {
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', () => resolve()));
  return `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
}

async function readBody(req: IncomingMessage): Promise<unknown> {
  const chunks: Buffer[] = [];
  for await (const chunk of req) chunks.push(chunk as Buffer);
  const text = Buffer.concat(chunks).toString('utf8');
  if (!text) return undefined;
  try {
    return JSON.parse(text);
  } catch {
    return text;
  }
}

/** A store a test didn't set up: any call throws, so a test can't pass by not reaching it. */
function notConfigured<T extends object>(what: string): T {
  return new Proxy({} as T, { get: (_t, prop) => () => Promise.reject(new Error(`harness: ${what}.${String(prop)} is not set up in this test`)) });
}

export async function startHarness(opts: {
  agentRoutes?: AgentRoutes; users?: AuthUser[]; now?: number; v2Router?: AppDeps['v2Router'];
  sessions?: AppDeps['sessions'];
  /** The old 30-day token shape; accepted by default here (asUser signs it), refused in production. */
  oldTokens?: AppDeps['oldTokens'];
  verifyApple?: AppDeps['verifyApple']; accounts?: AppDeps['accounts'];
  verifyGoogle?: AppDeps['verifyGoogle'];
  diagnostics?: AppDeps['diagnostics'];
  briefs?: AppDeps['briefs']; signAudio?: AppDeps['signAudio']; guesses?: AppDeps['guesses'];
  access?: AppDeps['access']; invites?: AppDeps['invites']; entries?: AppDeps['entries'];
  /** The count of wrong invite codes (a fresh one with the shipped limits by default) and the length of new codes (the config's by default). */
  inviteAttempts?: AppDeps['inviteAttempts']; inviteCodeLength?: AppDeps['inviteCodeLength'];
  memberInvitesPerPerson?: AppDeps['memberInvitesPerPerson'];
  startIngest?: AppDeps['startIngest'];
  startTitle?: AppDeps['startTitle'];
  versions?: AppDeps['versions'];
  build?: AppDeps['build'];
  brain?: AppDeps['brain'];
  keepAppleToken?: AppDeps['keepAppleToken'];
  testSignIn?: AppDeps['testSignIn'];
  account?: AppDeps['account'];
  /** Deletions on record for the refresh door's account_deleted; none by default. */
  deletionLookup?: AppDeps['deletionLookup'];
  accountSummary?: AppDeps['accountSummary'];
  podcasts?: AppDeps['podcasts'];
  episodeFeedback?: AppDeps['episodeFeedback'];
  onboarding?: AppDeps['onboarding'];
  corrections?: AppDeps['corrections'];
  you?: AppDeps['you'];
  conversation?: AppDeps['conversation'];
  threads?: AppDeps['threads'];
  breakModels?: AppDeps['breakModels'];
  threadSpend?: AppDeps['threadSpend'];
  reflectModel?: AppDeps['reflectModel'];
  lineVoice?: AppDeps['lineVoice'];
  sources?: AppDeps['sources'];
  oauthStates?: AppDeps['oauthStates'];
  goals?: AppDeps['goals'];
  shares?: AppDeps['shares'];
  devices?: AppDeps['devices'];
  entitlement?: AppDeps['entitlement']; verifyTransaction?: AppDeps['verifyTransaction']; paywallRequired?: AppDeps['paywallRequired']; readAppleMessage?: AppDeps['readAppleMessage'];
  notificationPreferences?: AppDeps['notificationPreferences'];
  imports?: AppDeps['imports'];
  /** A real user lookup (e.g. over PGlite) instead of the in-memory table; `asUser` then only signs. */
  userLookup?: AppDeps['users'];
  /** The agent client's timer (BE1.7): a test can make every agent timeout fire at once instead of waiting the door's real seconds. */
  agentTimer?: AgentClientConfig['setTimer'];
} = {}): Promise<Harness> {
  let routes: AgentRoutes = opts.agentRoutes ?? {};
  const agentCalls: Harness['agentCalls'] = [];
  const hanging = new Set<ServerResponse>();
  const agentServer = createServer(async (req, res) => {
    const url = new URL(req.url ?? '/', 'http://agent.test');
    const body = await readBody(req);
    agentCalls.push({ method: req.method ?? 'GET', path: url.pathname, body });
    const handler = routes[`${req.method} ${url.pathname}`];
    const reply: AgentReply = handler ? await handler(body, url) : { status: 404, body: { error: 'not found' } };
    if (reply === 'hang') {
      hanging.add(res);
      return;
    }
    if (reply === 'drop') {
      req.socket.destroy();
      return;
    }
    res.writeHead(reply.status, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify(reply.body ?? {}));
  });
  const agentUrl = await listen(agentServer);

  const users = new Map<string, AuthUser>((opts.users ?? []).map((u) => [u.id, u]));
  const clock = { now: opts.now ?? 1_800_000_000_000 };
  const limiter = new MemoryLimiter();
  const logLines: string[] = [];

  const app = createApp({
    agent: createAgentDoorClient({ baseUrl: agentUrl, internalSecret: process.env.INTERNAL_API_SECRET ?? '', ...(opts.agentTimer ? { setTimer: opts.agentTimer } : {}) }),
    limiter,
    now: () => clock.now,
    users: opts.userLookup ?? (async (id) => users.get(id) ?? null),
    log: createLog((line) => logLines.push(line)),
    ...(opts.v2Router ? { v2Router: opts.v2Router } : {}),
    ...(opts.oldTokens !== undefined ? { oldTokens: opts.oldTokens } : {}),
    diagnostics: opts.diagnostics ?? createDiagnosticsStore(memoryDiagnostics().backend),
    ...(opts.sessions ? { sessions: opts.sessions } : {}),
    ...(opts.verifyApple ? { verifyApple: opts.verifyApple } : {}),
    ...(opts.verifyGoogle ? { verifyGoogle: opts.verifyGoogle } : {}),
    ...(opts.accounts ? { accounts: opts.accounts } : {}),
    // Tests that use access or invites pass real stores (PGlite); anything else touching them fails loudly.
    access: opts.access ?? notConfigured('access'),
    invites: opts.invites ?? notConfigured('invites'),
    ...(opts.inviteAttempts ? { inviteAttempts: opts.inviteAttempts } : {}),
    ...(opts.inviteCodeLength ? { inviteCodeLength: opts.inviteCodeLength } : {}),
    ...(opts.memberInvitesPerPerson !== undefined ? { memberInvitesPerPerson: opts.memberInvitesPerPerson } : {}),
    briefs: opts.briefs ?? notConfigured<NonNullable<AppDeps['briefs']>>('briefs'),
    ...(opts.signAudio ? { signAudio: opts.signAudio } : {}),
    guesses: opts.guesses ?? notConfigured<NonNullable<AppDeps['guesses']>>('guesses'),
    goals: opts.goals ?? notConfigured<NonNullable<AppDeps['goals']>>('goals'),
    entries: opts.entries ?? notConfigured('entries'),
    shares: opts.shares ?? notConfigured<NonNullable<AppDeps['shares']>>('shares'),
    ...(opts.startIngest ? { startIngest: opts.startIngest } : {}),
    ...(opts.startTitle ? { startTitle: opts.startTitle } : {}),
    ...(opts.versions ? { versions: opts.versions } : {}),
    ...(opts.build ? { build: opts.build } : {}),
    ...(opts.brain ? { brain: opts.brain } : {}),
    ...(opts.keepAppleToken ? { keepAppleToken: opts.keepAppleToken } : {}),
    ...(opts.testSignIn !== undefined ? { testSignIn: opts.testSignIn } : {}),
    account: opts.account ?? notConfigured<NonNullable<AppDeps['account']>>('account'),
    deletionLookup: opts.deletionLookup ?? { exists: async () => false },
    accountSummary: opts.accountSummary ?? notConfigured<NonNullable<AppDeps['accountSummary']>>('accountSummary'),
    podcasts: opts.podcasts ?? notConfigured<NonNullable<AppDeps['podcasts']>>('podcasts'),
    ...(opts.episodeFeedback ? { episodeFeedback: opts.episodeFeedback } : {}),
    onboarding: opts.onboarding ?? notConfigured<NonNullable<AppDeps['onboarding']>>('onboarding'),
    imports: opts.imports ?? notConfigured<NonNullable<AppDeps['imports']>>('imports'),
    sources: opts.sources ?? notConfigured<NonNullable<AppDeps['sources']>>('sources'),
    oauthStates: opts.oauthStates ?? notConfigured<NonNullable<AppDeps['oauthStates']>>('oauthStates'),
    entitlement: opts.entitlement ?? notConfigured<NonNullable<AppDeps['entitlement']>>('entitlement'),
    ...(opts.readAppleMessage ? { readAppleMessage: opts.readAppleMessage } : {}),
    verifyTransaction: opts.verifyTransaction ?? (async () => ({ ok: false, reason: 'invalid' })),
    ...(opts.paywallRequired !== undefined ? { paywallRequired: opts.paywallRequired } : {}),
    devices: opts.devices ?? notConfigured<NonNullable<AppDeps['devices']>>('devices'),
    notificationPreferences: opts.notificationPreferences ?? notConfigured<NonNullable<AppDeps['notificationPreferences']>>('notificationPreferences'),
    corrections: opts.corrections ?? notConfigured<NonNullable<AppDeps['corrections']>>('corrections'),
    you: opts.you ?? notConfigured<NonNullable<AppDeps['you']>>('you'),
    conversation: opts.conversation ?? notConfigured<NonNullable<AppDeps['conversation']>>('conversation'),
    threads: opts.threads ?? notConfigured<NonNullable<AppDeps['threads']>>('threads'),
    breakModels: opts.breakModels ?? null,
    reflectModel: opts.reflectModel ?? null,
    lineVoice: opts.lineVoice ?? null,
    ...(opts.threadSpend ? { threadSpend: opts.threadSpend } : {}),
  });
  const appServer = createServer(app);
  const url = await listen(appServer);

  return {
    url,
    app,
    asUser(id) {
      if (!users.has(id)) users.set(id, { id, appleUserId: `apple-${id}` });
      const user = users.get(id)!;
      // Same claims as generateToken, but issued at the harness clock, so a test
      // can move the clock past expiry without real time passing.
      return jwt.sign({ userId: user.id, appleUserId: user.appleUserId, iat: Math.floor(clock.now / 1000) }, process.env.JWT_SECRET ?? '', { expiresIn: '30d' });
    },
    async request(method, path, body, headers = {}) {
      const res = await fetch(`${url}${path}`, {
        method,
        headers: { ...(body === undefined ? {} : { 'Content-Type': 'application/json' }), ...headers },
        ...(body === undefined ? {} : { body: typeof body === 'string' ? body : JSON.stringify(body) }),
      });
      const text = await res.text();
      let parsed: unknown = text;
      try {
        parsed = text ? JSON.parse(text) : undefined;
      } catch {
        parsed = text;
      }
      return { status: res.status, headers: res.headers, body: parsed };
    },
    setAgent(next) {
      routes = next;
    },
    agentCalls,
    clock,
    limiter,
    logLines,
    users,
    async close() {
      for (const res of hanging) res.destroy();
      appServer.closeAllConnections();
      agentServer.closeAllConnections();
      await Promise.all([
        new Promise<void>((resolve) => appServer.close(() => resolve())),
        new Promise<void>((resolve) => agentServer.close(() => resolve())),
      ]);
    },
  };
}
