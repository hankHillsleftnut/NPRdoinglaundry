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
      // PostgREST's aggregate returns one count per connection, never item content.
      const counts = rows(await db.from('source_items').select('connection_id,count()')
        .eq('user_id', userId).in('connection_id', connections.map((c) => String(c.id))).is('deleted_at', null));
      const withData = new Set(counts.filter((c) => Number(c.count) > 0).map((c) => String(c.connection_id)));
      return connections.map((c) => ({ ...c, hasData: withData.has(String(c.id)) }) as unknown as SourceConnection);
    },
  };
}
