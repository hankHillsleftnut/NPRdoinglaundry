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
  integration_jobs: { status: string }[];
  hasData: boolean;
}
export interface SourceStore { connections(userId: string): Promise<SourceConnection[]> }
interface Result { data: unknown; error: { code?: string } | null }
export interface SourceFilter extends PromiseLike<Result> {
  eq(column: string, value: unknown): SourceFilter;
  in(column: string, values: string[]): SourceFilter;
  is(column: string, value: null): SourceFilter;
  limit(count: number): SourceFilter;
}
export interface SourceDbClient { from(table: string): { select(columns: string): SourceFilter } }

function rows(result: Result): Record<string, unknown>[] {
  if (result.error) throw new Error('sources read failed');
  return (result.data ?? []) as Record<string, unknown>[];
}

export function supabaseSourceStore(db: SourceDbClient): SourceStore {
  return {
    async connections(userId) {
      const connections = rows(await db.from('integration_connections')
        .select('id,provider_id,status,disconnected_at,integration_sync_states(last_attempt_at,last_success_at,last_error,consecutive_failures),integration_jobs(status)')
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
  };
}
