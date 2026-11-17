export interface SourceSync {
  last_attempt_at: string | null;
  last_success_at: string | null;
  last_error: string | null;
  consecutive_failures: number;
}
export interface SourceConnection {
  id: string;
  provider_id: string;
  status: string;
  disconnected_at: string | null;
  integration_sync_states: SourceSync | null;
  /** The reads waiting or running. The times are what a fresh grant is bounded by (map.ts freshGrant). */
  integration_jobs: { status: string; created_at?: string | null; updated_at?: string | null }[];
  hasData: boolean;
}
export interface SourceStore {
  connections(userId: string): Promise<SourceConnection[]>;
  /** The on-phone half of connect: permission was granted, so the row reads `connected` (not the legacy `action_required`). */
  markConnected(userId: string, providerId: string, nowIso: string): Promise<void>;
  /** True when this person's connection already has a job under the brain's key (a replayed batch). */
  jobByKey(userId: string, providerId: string, brainKey: string): Promise<boolean>;
}
interface Result { data: unknown; error: { code?: string } | null }
export interface SourceFilter extends PromiseLike<Result> {
  eq(column: string, value: unknown): SourceFilter;
  in(column: string, values: string[]): SourceFilter;
  is(column: string, value: null): SourceFilter;
  limit(count: number): SourceFilter;
}
export interface SourceDbClient {
  from(table: string): {
    select(columns: string): SourceFilter;
    upsert(row: Record<string, unknown>, options: { onConflict: string }): PromiseLike<Result>;
  };
}

function rows(result: Result): Record<string, unknown>[] {
  if (result.error) throw new Error('sources read failed');
  return (result.data ?? []) as Record<string, unknown>[];
}

export function supabaseSourceStore(db: SourceDbClient): SourceStore {
  return {
    async connections(userId) {
      const connections = rows(await db.from('integration_connections')
        .select('id,provider_id,status,disconnected_at,integration_sync_states(last_attempt_at,last_success_at,last_error,consecutive_failures),integration_jobs(status,created_at,updated_at)')
        .eq('user_id', userId).in('integration_jobs.status', ['queued', 'leased', 'running']));
      if (!connections.length) return [];
      // One plain existence probe per connection (at most 19): no aggregate, which PostgREST
      // refuses unless db-aggregates-enabled, and no item content leaves the database.
      const probes = await Promise.all(connections.map(async (c) => ({
        id: String(c.id),
        found: rows(await db.from('source_items').select('id')
          .eq('user_id', userId).eq('connection_id', String(c.id)).is('deleted_at', null).limit(1)).length > 0,
      })));
      const withData = new Set(probes.filter((p) => p.found).map((p) => p.id));
      return connections.map((c) => ({
        ...c,
        // The brain's reader accepts an embedded one-to-one row as an object or a one-element array.
        integration_sync_states: (Array.isArray(c.integration_sync_states) ? c.integration_sync_states[0] : c.integration_sync_states) ?? null,
        hasData: withData.has(String(c.id)),
      }) as unknown as SourceConnection);
    },
    async markConnected(userId, providerId, nowIso) {
      const result = await db.from('integration_connections').upsert({
        user_id: userId, provider_id: providerId, collection_mode: 'native_ios', status: 'connected',
        connected_at: nowIso, last_verified_at: nowIso, disconnected_at: null,
      }, { onConflict: 'user_id,provider_id' });
      if (result.error) throw new Error('sources write failed');
    },
    async jobByKey(userId, providerId, brainKey) {
      const connection = rows(await db.from('integration_connections').select('id').eq('user_id', userId).eq('provider_id', providerId).limit(1))[0];
      if (!connection) return false;
      return rows(await db.from('integration_jobs').select('id').eq('connection_id', String(connection.id)).eq('idempotency_key', brainKey).limit(1)).length > 0;
    },
  };
}
