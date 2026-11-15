/**
 * Disconnecting a source (security sweep 15 Nov P4, founder decision F266: "If they disconnect a source, it
 * should just stop streaming information to it, but don't disconnect, don't get rid of any of the
 * information."). It used to only set status = 'disconnected', leaving the grant live and the token stored.
 * Now it marks the connection disconnected and asks the brain to stop it: queued syncs cancelled, the grant
 * revoked at the provider, the stored token deleted (the brain's integrations/disconnect.ts). No item or
 * anything learned from it is deleted; that stays the separate DELETE /connections/:id/data.
 *
 * The brain's step is idempotent, so a retried disconnect is safe.
 */
import { supabaseAdmin, Tables } from '../utils/supabase.js';
import { requestAgentIntegrationDisconnect } from '../services/agent-client.js';

export interface DisconnectDeps {
  /** Marks the person's matching connections disconnected and returns their ids (none when nothing matched). */
  markDisconnected(userId: string, match: { connectionId: string } | { providerId: string }, nowIso: string): Promise<string[]>;
  /** The brain stops the connection: cancels queued syncs, revokes the grant, deletes the stored token. */
  stop(connectionId: string, userId: string): Promise<unknown>;
  now(): number;
}

export type DisconnectOutcome = { outcome: 'not_found' } | { outcome: 'disconnected'; connectionIds: string[] };

export async function disconnectSource(deps: DisconnectDeps, userId: string, match: { connectionId: string } | { providerId: string }): Promise<DisconnectOutcome> {
  const ids = await deps.markDisconnected(userId, match, new Date(deps.now()).toISOString());
  if (ids.length === 0) return { outcome: 'not_found' };
  for (const id of ids) await deps.stop(id, userId);
  return { outcome: 'disconnected', connectionIds: ids };
}

export const supabaseDisconnectDeps: DisconnectDeps = {
  async markDisconnected(userId, match, nowIso) {
    let query = supabaseAdmin.from(Tables.INTEGRATION_CONNECTIONS)
      .update({ status: 'disconnected', disconnected_at: nowIso })
      .eq('user_id', userId);
    query = 'connectionId' in match ? query.eq('id', match.connectionId) : query.eq('provider_id', match.providerId);
    const { data, error } = await query.select('id');
    if (error) throw new Error(`disconnect failed (${error.code ?? 'unknown'})`);
    return ((data ?? []) as { id: string }[]).map((row) => row.id);
  },
  stop: (connectionId, userId) => requestAgentIntegrationDisconnect(connectionId, userId),
  now: Date.now,
};
