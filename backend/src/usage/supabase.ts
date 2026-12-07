import type { SupabaseClient } from '@supabase/supabase-js';
import type { UsageRow } from './events.js';

/** Errors carry the code only: a database message can carry row values. */
function fail(what: string, error: { code?: string; name?: string }): never {
  throw new Error(`usage ${what} failed (${error.code ?? error.name ?? 'unknown'})`);
}

export function supabaseUsageInsert(db: SupabaseClient) {
  return async (rows: UsageRow[]): Promise<void> => {
    const { error } = await db.from('usage_events').insert(rows);
    if (error) fail('insert', error);
  };
}

export function supabaseUsagePurge(db: SupabaseClient) {
  return async (cutoffIso: string, batch: number): Promise<number> => {
    const { data, error } = await db.rpc('purge_usage_events', { cutoff: cutoffIso, batch });
    if (error) fail('purge', error);
    return typeof data === 'number' ? data : 0;
  };
}
