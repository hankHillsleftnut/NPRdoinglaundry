import { z } from 'zod';
import { INTEGRATION_CATALOG, type IntegrationCatalogEntry } from '../services/integration-catalog.js';
import { SOURCE_COPY, SHARED_GRANTS } from './copy.js';
import type { SourceConnection, SourceSync } from './store.js';

export const Source = z.object({
  id: z.string(), name: z.string(), where: z.enum(['onPhone', 'account', 'file', 'unknown']),
  status: z.enum(['connected', 'syncing', 'needsYou', 'notConnected', 'comingSoon', 'unknown']),
  purpose: z.string(), problem: z.string().nullable(), reads: z.string().nullable(), helpsMeSee: z.string().nullable(),
  lastReadAt: z.string().datetime().nullable(), hasData: z.boolean(), sharedGrant: z.string().nullable(),
}).strict();
export const SourcesResponse = z.object({ sources: z.array(Source) }).strict();
export type Source = z.infer<typeof Source>;

export function sourceStatus(entry: IntegrationCatalogEntry, connection: SourceConnection | null, sync = connection?.integration_sync_states, jobs = connection?.integration_jobs ?? [], offered = false, now = Date.now()): Source['status'] {
  if (!connection || connection.status === 'disconnected' || connection.disconnected_at) {
    return !offered && ['in_development', 'approval_required', 'verification_required', 'access_review'].includes(entry.availability) ? 'comingSoon' : 'notConnected';
  }
  if (!['connected', 'action_required', 'expired', 'error'].includes(connection.status)) return 'unknown';
  // The caller's sync and jobs decide, as they always have; problemLine reads the same ones.
  const seen = { ...connection, integration_sync_states: sync ?? null, integration_jobs: jobs };
  return problemLine(entry, seen, sync ?? null, 'UTC', now) !== undefined ? 'needsYou'
    : freshGrant(entry, seen, sync ?? null, now) ? 'syncing'
    : connection.status === 'action_required' ? 'unknown'
    : reading(jobs) ? 'syncing' : 'connected';
}

const ACTIVE_JOBS = ['queued', 'leased', 'running'];
const reading = (jobs: { status: string }[]) => jobs.some((j) => ACTIVE_JOBS.includes(j.status));

/** How long a fresh grant's first read may wait or run and still be shown as "syncing" (review of #410). */
export const FRESH_GRANT_MAX_MS = 30 * 60_000;

/**
 * A grant that was just given (B70, 16 Nov): the OAuth return writes the row as `action_required` and
 * queues the first read, and the brain turns it `connected` (or `error`) when that read ends. The brain
 * never writes `action_required` for a lost sign-in (that is `expired` / `error`), so on an account
 * source `action_required` with a read waiting or running, and no failed read, is "reading for the first
 * time", not "sign in again". Without a read in the queue it stays needs-you: consent was started and
 * never finished, or the first read could not be queued.
 *
 * Bounded in time: the read must have been queued within FRESH_GRANT_MAX_MS (the job's `created_at`,
 * which a re-lease cannot move; `updated_at` only when that is all the row has). A read stuck longer
 * than that, or a job with no readable time, is not "syncing": the row goes back to needs-you rather
 * than saying "syncing" for ever.
 */
export function freshGrant(entry: IntegrationCatalogEntry, connection: SourceConnection, sync: SourceSync | null, now = Date.now()): boolean {
  if (entry.collectionMode !== 'oauth_api' || connection.status !== 'action_required' || (sync?.consecutive_failures ?? 0) !== 0) return false;
  return (connection.integration_jobs ?? []).some((job) => {
    if (!ACTIVE_JOBS.includes(job.status)) return false;
    const queuedAt = Date.parse(job.created_at ?? job.updated_at ?? '');
    return Number.isFinite(queuedAt) && now - queuedAt < FRESH_GRANT_MAX_MS;
  });
}

/**
 * What the stored state can honestly say. `action_required` is also written when an on-phone or file
 * source is merely waiting for its first permission or upload (routes/integrations.ts native-connected,
 * import start) and on reconnect, and the row carries no kind column. So:
 *  - `expired`, and `action_required` on an account source: the person must sign in again, unless the
 *    grant is fresh and its first read was queued in the last 30 minutes (freshGrant, B70): that is `syncing`;
 *  - `error`, or 3+ failures: it stopped reading (weekday from the last attempt);
 *  - `action_required` on an on-phone or file source with no failures: pending, which the stored state
 *    cannot tell from needs-you, so it is `unknown` with no problem line.
 * Returns undefined when nothing is wrong.
 */
export function problemLine(entry: IntegrationCatalogEntry, connection: SourceConnection, sync: SourceSync | null, timeZone = 'UTC', now = Date.now()): string | undefined {
  const stopped = () => {
    if (!sync?.last_attempt_at) return 'stopped reading';
    const weekday = new Intl.DateTimeFormat('en-GB', { weekday: 'long', timeZone }).format(new Date(sync.last_attempt_at));
    return `stopped reading on ${weekday.toLowerCase()}`;
  };
  const account = entry.collectionMode === 'oauth_api';
  if (connection.status === 'expired') return account ? 'needs you to sign in again' : stopped();
  if (connection.status === 'action_required' && account) return freshGrant(entry, connection, sync, now) ? undefined : 'needs you to sign in again';
  if (connection.status === 'error' || (sync?.consecutive_failures ?? 0) >= 3) return stopped();
  return undefined;
}

export function toSource(entry: IntegrationCatalogEntry, connection: SourceConnection | null, timeZone = 'UTC', offered = false, now = Date.now()): Source {
  const status = sourceStatus(entry, connection, undefined, undefined, offered, now);
  const sync = connection?.integration_sync_states ?? null;
  const { draft: _draft, ...copy } = SOURCE_COPY[entry.id]!;
  return {
    id: entry.id, ...copy,
    where: ({ native_ios: 'onPhone', oauth_api: 'account', data_export: 'file' } as const)[entry.collectionMode] ?? 'unknown',
    status, problem: status === 'needsYou' && connection ? problemLine(entry, connection, sync, timeZone, now) ?? null : null,
    lastReadAt: sync?.last_success_at ? new Date(sync.last_success_at).toISOString() : null,
    hasData: connection?.hasData ?? false, sharedGrant: SHARED_GRANTS[entry.id] ?? null,
  };
}

export function order(sources: Source[]): Source[] {
  const rank = (s: Source) => s.status === 'connected' || s.status === 'syncing' ? 0 : s.status === 'needsYou' ? 1 : 2;
  return [...sources].sort((a, b) => rank(a) - rank(b) || INTEGRATION_CATALOG.findIndex((e) => e.id === a.id) - INTEGRATION_CATALOG.findIndex((e) => e.id === b.id));
}
