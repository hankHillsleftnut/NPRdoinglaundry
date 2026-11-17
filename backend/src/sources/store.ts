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
  /** supabase-js has it; a client without it (older tests) is read the one-probe-per-connection way. */
  rpc?(fn: 'sources_with_data', args: { p_user: string }): PromiseLike<Result>;
  from(table: string): {
    select(columns: string): SourceFilter;
    upsert(row: Record<string, unknown>, options: { onConflict: string }): PromiseLike<Result>;
  };
}

function rows(result: Result): Record<string, unknown>[] {
  if (result.error) throw new Error('sources read failed');
  return (result.data ?? []) as Record<string, unknown>[];
}

/**
 * How long "the database has no sources_with_data" is trusted before it is asked for again (B8): the function
 * is migration 047, which may be applied while this server keeps running.
 */
export const NO_FUNCTION_TTL_MS = 5 * 60_000;

export function supabaseSourceStore(db: SourceDbClient, opts: { now?: () => number } = {}): SourceStore {
  const now = opts.now ?? Date.now;
  let noFunctionAt: number | null = null;
  /**
   * The ids of the person's connections that hold any data, in one read (047's sources_with_data), or null
   * when that cannot be answered (no such function yet, the brain's tables missing, any error): the caller
   * then probes each connection as before, so a failure here never fails the page.
   */
  async function withDataInOneRead(userId: string): Promise<Set<string> | null> {
    if (!db.rpc || (noFunctionAt !== null && now() - noFunctionAt < NO_FUNCTION_TTL_MS)) return null;
    let answer: Result;
    try {
      answer = await db.rpc('sources_with_data', { p_user: userId });
    } catch {
      return null;
    }
    if (answer.error || !Array.isArray(answer.data) || !answer.data.every((id) => typeof id === 'string')) {
      noFunctionAt = now();
      return null;
    }
    noFunctionAt = null;
    return new Set(answer.data as string[]);
  }
  return {
    async connections(userId) {
      // The two reads do not depend on each other, so they go out together (withDataInOneRead never rejects).
      const [list, inOneRead] = await Promise.all([db.from('integration_connections')
        .select('id,provider_id,status,disconnected_at,integration_sync_states(last_attempt_at,last_success_at,last_error,consecutive_failures),integration_jobs(status,created_at,updated_at)')
        .eq('user_id', userId).in('integration_jobs.status', ['queued', 'leased', 'running']), withDataInOneRead(userId)]);
      const connections = rows(list);
      if (!connections.length) return [];
      let withData = inOneRead;
      if (withData === null) {
        // One plain existence probe per connection (at most 19): no aggregate, which PostgREST
        // refuses unless db-aggregates-enabled, and no item content leaves the database.
        const probes = await Promise.all(connections.map(async (c) => ({
          id: String(c.id),
          found: rows(await db.from('source_items').select('id')
            .eq('user_id', userId).eq('connection_id', String(c.id)).is('deleted_at', null).limit(1)).length > 0,
        })));
        withData = new Set(probes.filter((p) => p.found).map((p) => p.id));
      }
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
