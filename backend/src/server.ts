import './services/telemetry.js';
import { createApp } from './app.js';
import { config } from './utils/config.js';
import { supabaseUserLookup } from './middleware/auth.js';
import { applyServerTimeouts } from './server-settings.js';
import { createAgentDoorClient } from './doors/agent.js';
import { createDiagnosticsStore } from './diagnostics/store.js';
import { supabaseDiagnosticsBackend } from './diagnostics/supabase-backend.js';
import { startDiagnosticsPurge } from './diagnostics/purge.js';
import { captureException } from './services/telemetry.js';
import { apnsSettingsFrom, createApnsClient, pushSendEnabled } from './push/apns.js';
import { supabasePushStore } from './push/store.js';
import { createPushSender, startPushSender, type Teaser } from './push/sender.js';
import { createAgentCaller } from './services/agent-client.js';
import { supabaseAccessStore, type AccessRpcClient } from './access/store.js';
import { supabaseInviteStore } from './invites/store.js';
import { supabaseEntryStore } from './entries/store.js';
import { supabaseAdmin } from './utils/supabase.js';
import { supabaseDeletionStore } from './account/store.js';
import { createAccountDeletion, createBrainSweep, startDeletionSweeper, supabaseGrantCheck } from './account/deletion.js';
import { createAppleDeletionTools } from './services/apple-tokens.js';
import { log } from './utils/log.js';
import { createUsageWriter, flushOnShutdown, startUsagePurge, usageEventsEnabled, withUsage } from './usage/events.js';
import { supabaseUsageInsert, supabaseUsagePurge } from './usage/supabase.js';

const diagnostics = createDiagnosticsStore(supabaseDiagnosticsBackend(supabaseAdmin));
const rpc = supabaseAdmin as unknown as AccessRpcClient;

// Account deletion (BE0.7): migration 028's functions, Apple only with
// APPLE_REVOKE_ENABLED on (a bad Apple config stops the start, as for sign-in),
// the brain's sweep over the internal secret.
const appleForDeletion = createAppleDeletionTools({ settings: config.apple });
const account = createAccountDeletion({
  store: supabaseDeletionStore(rpc),
  ...(appleForDeletion ? { apple: appleForDeletion } : {}),
  brain: createBrainSweep({ baseUrl: config.agent.serviceUrl, internalSecret: config.agent.internalSecret }),
  // P5: the users row isn't deleted while a stored Google grant may still be live and unrevoked.
  grants: supabaseGrantCheck(supabaseAdmin as unknown as Parameters<typeof supabaseGrantCheck>[0]),
  diagnostics,
  now: Date.now,
  report: (err, where) => captureException(err, { job: where }),
});

// Usage events (migration 048): the door log also kept in usage_events for the tester dashboard. Off unless
// USAGE_EVENTS_ENABLED is exactly "true"; turn it on only after 048 is applied, or every write fails (reported, dropped).
const usage = usageEventsEnabled(process.env.USAGE_EVENTS_ENABLED)
  ? createUsageWriter({ insert: supabaseUsageInsert(supabaseAdmin), report: (err, dropped) => captureException(err, { job: 'usage.write', dropped }) })
  : null;

/** The real server: real dependencies, then listen. `npm start` reaches this through index.ts. */
const app = createApp({
  agent: createAgentDoorClient({ baseUrl: config.agent.serviceUrl, internalSecret: config.agent.internalSecret }),
  now: Date.now,
  users: supabaseUserLookup,
  diagnostics,
  access: supabaseAccessStore(rpc),
  invites: supabaseInviteStore(rpc),
  entries: supabaseEntryStore(rpc),
  account,
  ...(usage ? { log: withUsage(log, usage, Date.now), usage } : {}),
});

console.log('Legacy backend crons are disabled. Agent crons own ingestion and podcasts.');

const server = app.listen(config.server.port, () => {
  console.log(`Server running on port ${config.server.port}`);
  console.log(`Environment: ${config.server.nodeEnv}`);
});

applyServerTimeouts(server);

// Diagnostics reports are kept 30 days (DG.1).
startDiagnosticsPurge(diagnostics, { now: Date.now, report: (err) => captureException(err, { job: 'diagnostics.purge' }) });

// Usage events are kept 90 days.
if (usage) {
  flushOnShutdown(usage);
  startUsagePurge({ purge: supabaseUsagePurge(supabaseAdmin), now: Date.now, report: (err) => captureException(err, { job: 'usage.purge' }) });
  console.log('[usage] events on');
} else {
  console.log('[usage] events off (USAGE_EVENTS_ENABLED is not "true")');
}

// Unfinished deletions (a crash or a redeploy after the lock) are finished: at start, then every five minutes.
startDeletionSweeper(account, { report: (err) => captureException(err, { job: 'account.delete.sweep' }) });

// The "it's ready" push (change 52): off unless APNS_KEY, APNS_KEY_ID, APNS_TEAM_ID and APNS_TOPIC are all set
// (and PUSH_SEND_ENABLED is not "false"). Off, nothing is built, nothing connects and the brain is never asked.
const apns = apnsSettingsFrom(process.env);
if (apns) {
  const callAgent = createAgentCaller();
  startPushSender(createPushSender({
    store: supabasePushStore(rpc),
    apns: createApnsClient(apns),
    teaser: (userId, kind, id) => callAgent<Teaser>('/notifications/teaser', { userId, kind, id }, 45_000),
    now: Date.now,
    log: (line) => console.log(line),
    report: (err) => captureException(err, { job: 'push.send' }),
  }));
  console.log('[push] sender on');
} else {
  console.log(pushSendEnabled(process.env.PUSH_SEND_ENABLED) ? '[push] sender off (APNs is not configured)' : '[push] sender off (PUSH_SEND_ENABLED is set to something other than true, 1, on or yes)');
}

export default app;
