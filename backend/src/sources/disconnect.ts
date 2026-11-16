/**
 * Disconnecting a source (security sweep 15 Nov P4, founder decision F266: "If they disconnect a source, it
 * should just stop streaming information to it, but don't disconnect, don't get rid of any of the
 * information."). It used to only set status = 'disconnected', leaving the grant live and the token stored.
 * Now it asks the brain to stop the connection: queued syncs cancelled, the grant revoked at the provider, the
 * stored token deleted (the brain's integrations/disconnect.ts), and only then marks it disconnected. No item
 * or anything learned from it is deleted; that stays the separate DELETE /connections/:id/data.
 *
 * Stop first, mark after (review of #402): if the brain can't be reached the row stays connected, so the app
 * still shows the source as on and the person can try again. Every matching connection is tried, so one
 * failure doesn't leave the later ones un-stopped. The brain's step is idempotent, so a retry is safe.
 */
import { supabaseAdmin, Tables } from '../utils/supabase.js';
import { requestAgentIntegrationDisconnect } from '../services/agent-client.js';

export interface DisconnectDeps {
  /** The ids of the person's matching connections (none when nothing matched). */
  find(userId: string, match: DisconnectMatch): Promise<string[]>;
  /** Marks these connections of the person disconnected. */
  markDisconnected(userId: string, connectionIds: string[], nowIso: string): Promise<void>;
  /** The brain stops the connection: cancels queued syncs, revokes the grant, deletes the stored token. */
  stop(connectionId: string, userId: string): Promise<unknown>;
  now(): number;
}

export type DisconnectMatch = { connectionId: string } | { providerId: string };
export type DisconnectOutcome = { outcome: 'not_found' } | { outcome: 'disconnected'; connectionIds: string[] };

export async function disconnectSource(deps: DisconnectDeps, userId: string, match: DisconnectMatch): Promise<DisconnectOutcome> {
  const ids = await deps.find(userId, match);
  if (ids.length === 0) return { outcome: 'not_found' };
  const stops = await Promise.allSettled(ids.map((id) => deps.stop(id, userId)));
  const stopped = ids.filter((_, i) => stops[i]?.status === 'fulfilled');
  if (stopped.length > 0) await deps.markDisconnected(userId, stopped, new Date(deps.now()).toISOString());
  const failed = ids.length - stopped.length;
  if (failed > 0) throw new Error(`disconnect: brain stop failed for ${failed} of ${ids.length} connection(s)`);
  return { outcome: 'disconnected', connectionIds: ids };
}

export const supabaseDisconnectDeps: DisconnectDeps = {
  async find(userId, match) {
    let query = supabaseAdmin.from(Tables.INTEGRATION_CONNECTIONS).select('id').eq('user_id', userId);
    query = 'connectionId' in match ? query.eq('id', match.connectionId) : query.eq('provider_id', match.providerId);
    const { data, error } = await query;
    if (error) throw new Error(`disconnect failed (${error.code ?? 'unknown'})`);
    return ((data ?? []) as { id: string }[]).map((row) => row.id);
  },
  async markDisconnected(userId, connectionIds, nowIso) {
    const { error } = await supabaseAdmin.from(Tables.INTEGRATION_CONNECTIONS)
      .update({ status: 'disconnected', disconnected_at: nowIso })
      .eq('user_id', userId)
      .in('id', connectionIds);
    if (error) throw new Error(`disconnect failed (${error.code ?? 'unknown'})`);
  },
  stop: (connectionId, userId) => requestAgentIntegrationDisconnect(connectionId, userId),
  now: Date.now,
};
