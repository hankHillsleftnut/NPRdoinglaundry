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

export function sourceStatus(entry: IntegrationCatalogEntry, connection: SourceConnection | null, sync = connection?.integration_sync_states, jobs = connection?.integration_jobs ?? []): Source['status'] {
  if (!connection || connection.status === 'disconnected' || connection.disconnected_at) {
    return ['in_development', 'approval_required', 'verification_required', 'access_review'].includes(entry.availability) ? 'comingSoon' : 'notConnected';
  }
  if (!['connected', 'action_required', 'expired', 'error'].includes(connection.status)) return 'unknown';
  if (connection.status !== 'connected' || (sync?.consecutive_failures ?? 0) >= 3) return 'needsYou';
  return jobs.some((j) => ['queued', 'leased', 'running'].includes(j.status)) ? 'syncing' : 'connected';
}

export function problemLine(connection: SourceConnection, sync: SourceSync | null, timeZone = 'UTC'): string {
  if (!sync?.last_error && ['action_required', 'expired'].includes(connection.status)) return 'needs you to sign in again';
  if (sync?.last_attempt_at) {
    const weekday = new Intl.DateTimeFormat('en-GB', { weekday: 'long', timeZone }).format(new Date(sync.last_attempt_at));
    return `stopped reading on ${weekday.toLowerCase()}`;
  }
  return 'needs you to sign in again';
}

export function toSource(entry: IntegrationCatalogEntry, connection: SourceConnection | null, timeZone = 'UTC'): Source {
  const status = sourceStatus(entry, connection);
  const sync = connection?.integration_sync_states ?? null;
  return {
    id: entry.id, ...SOURCE_COPY[entry.id]!,
    where: ({ native_ios: 'onPhone', oauth_api: 'account', data_export: 'file' } as const)[entry.collectionMode] ?? 'unknown',
    status, problem: status === 'needsYou' && connection ? problemLine(connection, sync, timeZone) : null,
    lastReadAt: sync?.last_success_at ? new Date(sync.last_success_at).toISOString() : null,
    hasData: connection?.hasData ?? false, sharedGrant: SHARED_GRANTS[entry.id] ?? null,
  };
}

export function order(sources: Source[]): Source[] {
  const rank = (s: Source) => s.status === 'connected' || s.status === 'syncing' ? 0 : s.status === 'needsYou' ? 1 : 2;
  return [...sources].sort((a, b) => rank(a) - rank(b) || INTEGRATION_CATALOG.findIndex((e) => e.id === a.id) - INTEGRATION_CATALOG.findIndex((e) => e.id === b.id));
}
