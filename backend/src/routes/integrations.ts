import { Router, type Request, type Response } from 'express';
import { createHash, randomBytes, randomUUID } from 'crypto';
import { INTEGRATION_CATALOG } from '../services/integration-catalog.js';
import { supabaseAdmin, Tables } from '../utils/supabase.js';
import { IngestIntegrationItemsSchema } from '../types/index.js';
import {
  enqueueAgentIntegrationBatch,
  queueAgentIntegrationImport,
  requestAgentIntegrationDataDeletion,
  requestAgentIntegrationSync,
  storeAgentIntegrationCredentials,
} from '../services/agent-client.js';
import {
  buildOAuthAuthorizationUrl,
  buildOAuthTokenRequest,
  getOAuthProvider,
  getOAuthProviderReadiness,
  grantedMemberIds,
  listOAuthProviderReadiness,
  withoutMembers,
} from '../services/oauth-providers.js';
import { blockedBundleMembers } from '../sources/connect.js';
import { config } from '../utils/config.js';
import { disconnectSource, supabaseDisconnectDeps } from '../sources/disconnect.js';

export const integrationsRouter = Router();

function sha256(value: string): string {
  return createHash('sha256').update(value).digest('hex');
}

function base64url(bytes: Buffer): string {
  return bytes.toString('base64url');
}

/** The database calls the connection bookkeeping makes (the service-role client; a test passes its own). */
type ConnectionsDb = Pick<typeof supabaseAdmin, 'from'>;

/** The connection row, whether this call created it, and the status it had before (null when created). */
interface EnsuredConnection { id: string; created: boolean; previousStatus: string | null }

async function ensureConnection(userId: string, providerId: string, collectionMode: string, status = 'action_required', db: ConnectionsDb = supabaseAdmin): Promise<EnsuredConnection> {
  const now = new Date().toISOString();
  const { data: existing, error: existingError } = await db
    .from(Tables.INTEGRATION_CONNECTIONS)
    .select('id,status')
    .eq('user_id', userId)
    .eq('provider_id', providerId)
    .maybeSingle();
  if (existingError) throw new Error(`Failed to load integration connection: ${existingError.message}`);
  if (existing) {
    const { data, error } = await db.from(Tables.INTEGRATION_CONNECTIONS)
      .update({ collection_mode: collectionMode, disconnected_at: null })
      .eq('id', existing.id)
      .select('id')
      .single();
    if (error || !data) throw new Error(`Failed to update integration connection: ${error?.message ?? 'no row'}`);
    return { id: String(data.id), created: false, previousStatus: typeof existing.status === 'string' ? existing.status : null };
  }
  const { data, error } = await db
    .from(Tables.INTEGRATION_CONNECTIONS)
    .insert({
      user_id: userId,
      provider_id: providerId,
      collection_mode: collectionMode,
      status,
      connected_at: now,
      last_verified_at: status === 'connected' ? now : null,
      disconnected_at: null,
    })
    .select('id')
    .single();
  if (error || !data) throw new Error(`Failed to create integration connection: ${error?.message ?? 'no row'}`);
  return { id: String(data.id), created: true, previousStatus: null };
}

/**
 * A member whose connection row exists but whose credentials or first read did not go through
 * (review of #410). Left alone the row would sit at `action_required` with nothing queued, which
 * reads "sign in again" while the return told the app "syncing". So the row is made to say what
 * happened:
 *  - a row this return created is removed (the source reads not connected; connect again starts clean,
 *    and anything the brain stored for it goes with the row);
 *  - a row that was already there and never got past `action_required` becomes `error`;
 *  - any other row (connected, expired, error, disconnected) keeps the status it had: this return
 *    changed nothing that status describes.
 * Never throws: the member's own failure is what gets reported.
 */
async function undoFailedMember(db: ConnectionsDb, connection: EnsuredConnection, memberId: string): Promise<void> {
  try {
    if (connection.created) {
      const { error } = await db.from(Tables.INTEGRATION_CONNECTIONS).delete().eq('id', connection.id);
      if (error) throw new Error('delete refused');
    } else if (connection.previousStatus === 'action_required') {
      const { error } = await db.from(Tables.INTEGRATION_CONNECTIONS).update({ status: 'error' }).eq('id', connection.id).eq('status', 'action_required');
      if (error) throw new Error('update refused');
    }
  } catch {
    // The provider id only: never an error's text.
    console.error(`[integrations] OAuth callback: could not tidy the failed member ${memberId}`);
  }
}

integrationsRouter.get('/catalog', (_req, res) => {
  res.json({
    success: true,
    data: INTEGRATION_CATALOG,
  });
});

integrationsRouter.get('/', async (req, res) => {
  try {
    const { data, error } = await supabaseAdmin
      .from(Tables.INTEGRATION_CONNECTIONS)
      .select('id, provider_id, collection_mode, status, granted_scopes, provider_account_label, connected_at, last_verified_at, metadata')
      .eq('user_id', req.user!.id);

    if (error) throw error;

    const connections = new Map((data ?? []).map((row) => [row.provider_id, row]));
    res.json({
      success: true,
      data: INTEGRATION_CATALOG.map((provider) => ({
        ...provider,
        connection: connections.get(provider.id) ?? null,
      })),
    });
  } catch (err) {
    res.status(500).json({
      success: false,
      error: err instanceof Error ? err.message : 'Failed to load integrations',
    });
  }
});

integrationsRouter.get('/connections', async (req, res) => {
  try {
    const { data, error } = await supabaseAdmin
      .from(Tables.INTEGRATION_CONNECTIONS)
      .select('id,provider_id,collection_mode,status,granted_scopes,provider_account_label,connected_at,last_verified_at,metadata,integration_sync_states(last_attempt_at,last_success_at,last_error,consecutive_failures),integration_jobs(id,status,job_type,created_at,completed_at)')
      .eq('user_id', req.user!.id);
    if (error) throw error;
    res.json({ success: true, data: data ?? [] });
  } catch (err) {
    res.status(500).json({ success: false, error: err instanceof Error ? err.message : 'Failed to load connections' });
  }
});

integrationsRouter.get('/readiness', (_req, res) => {
  res.json({ success: true, data: listOAuthProviderReadiness() });
});

integrationsRouter.post('/:providerId/native-connected', async (req, res) => {
  try {
    const provider = INTEGRATION_CATALOG.find((entry) => entry.id === req.params.providerId);
    if (!provider || provider.collectionMode !== 'native_ios') {
      res.status(400).json({ success: false, error: 'Provider is not a native integration' });
      return;
    }

    const now = new Date().toISOString();
    const { data, error } = await supabaseAdmin
      .from(Tables.INTEGRATION_CONNECTIONS)
      .upsert({
        user_id: req.user!.id,
        provider_id: provider.id,
        collection_mode: provider.collectionMode,
        status: 'action_required',
        connected_at: now,
        last_verified_at: now,
        disconnected_at: null,
        metadata: req.body?.metadata ?? {},
      }, { onConflict: 'user_id,provider_id' })
      .select('id, provider_id, collection_mode, status, connected_at, last_verified_at')
      .single();

    if (error) throw error;
    res.json({ success: true, data });
  } catch (err) {
    res.status(500).json({
      success: false,
      error: err instanceof Error ? err.message : 'Failed to record native integration',
    });
  }
});

// Disconnect (P4, F266): the brain stops it (queued syncs cancelled, grant revoked, stored token deleted), then
// it is marked disconnected; a failed stop leaves it connected, so it can be tried again. No data is deleted; that is DELETE /connections/:id/data.
async function disconnect(req: Request, res: Response, match: { connectionId: string } | { providerId: string }): Promise<void> {
  try {
    const result = await disconnectSource(supabaseDisconnectDeps, req.user!.id, match);
    if (result.outcome === 'not_found') {
      res.status(404).json({ success: false, error: 'Connection not found' });
      return;
    }
    res.json({ success: true });
  } catch (err) {
    console.error('[integrations] disconnect failed:', err instanceof Error ? err.message : 'unknown');
    res.status(500).json({ success: false, error: 'Failed to disconnect integration' });
  }
}

integrationsRouter.delete('/:providerId', (req, res) => disconnect(req, res, { providerId: req.params.providerId }));

integrationsRouter.delete('/connections/:connectionId', (req, res) => disconnect(req, res, { connectionId: req.params.connectionId }));

integrationsRouter.post('/:providerId/items', async (req, res) => {
  const provider = INTEGRATION_CATALOG.find((entry) => entry.id === req.params.providerId);
  if (!provider) {
    res.status(404).json({ success: false, error: 'Unknown integration provider' });
    return;
  }

  const validation = IngestIntegrationItemsSchema.safeParse(req.body);
  if (!validation.success) {
    res.status(400).json({
      success: false,
      error: 'Invalid integration item batch',
      details: validation.error.errors,
    });
    return;
  }

  try {
    const idempotencyKey = validation.data.idempotencyKey
      ?? `legacy:${sha256(JSON.stringify({ providerId: provider.id, body: validation.data }))}`;
    const result = await enqueueAgentIntegrationBatch({
      userId: req.user!.id,
      providerId: provider.id,
      collectionMode: provider.collectionMode,
      idempotencyKey,
      ...validation.data,
    });
    res.status(202).json({
      success: true,
      data: result,
    });
  } catch (err) {
    res.status(500).json({
      success: false,
      error: err instanceof Error ? err.message : 'Failed to ingest integration items',
    });
  }
});

integrationsRouter.post('/:providerId/device-batches', async (req, res) => {
  const provider = INTEGRATION_CATALOG.find((entry) => entry.id === req.params.providerId);
  if (!provider || provider.collectionMode !== 'native_ios') {
    res.status(400).json({ success: false, error: 'Provider is not a native iOS integration' });
    return;
  }
  const validation = IngestIntegrationItemsSchema.safeParse(req.body);
  if (!validation.success) {
    res.status(400).json({ success: false, error: 'Invalid integration item batch', details: validation.error.errors });
    return;
  }
  try {
    const idempotencyKey = validation.data.idempotencyKey
      ?? `device:${sha256(JSON.stringify({ providerId: provider.id, body: validation.data }))}`;
    const result = await enqueueAgentIntegrationBatch({
      userId: req.user!.id,
      providerId: provider.id,
      collectionMode: 'native_ios',
      idempotencyKey,
      ...validation.data,
    });
    res.status(202).json({ success: true, data: result });
  } catch (err) {
    res.status(500).json({ success: false, error: err instanceof Error ? err.message : 'Failed to queue device batch' });
  }
});

integrationsRouter.post('/:providerId/imports', async (req, res) => {
  const provider = INTEGRATION_CATALOG.find((entry) => entry.id === req.params.providerId);
  if (!provider) {
    res.status(404).json({ success: false, error: 'Unknown integration provider' });
    return;
  }
  const filename = typeof req.body?.filename === 'string' ? req.body.filename : '';
  const contentType = typeof req.body?.contentType === 'string' ? req.body.contentType : 'application/octet-stream';
  const byteSize = Number(req.body?.byteSize ?? 0);
  if (!filename || !Number.isFinite(byteSize) || byteSize <= 0 || byteSize > 1024 * 1024 * 1024) {
    res.status(400).json({ success: false, error: 'A filename and byteSize between 1 byte and 1 GB are required' });
    return;
  }
  try {
    const connection = await ensureConnection(req.user!.id, provider.id, 'data_export', 'action_required');
    const importId = randomUUID();
    const extension = filename.includes('.') ? filename.slice(filename.lastIndexOf('.')).toLowerCase() : '';
    const storagePath = `${req.user!.id}/${provider.id}/${importId}${extension}`;
    const { data: signed, error: signedError } = await supabaseAdmin.storage
      .from('integration-imports')
      .createSignedUploadUrl(storagePath);
    if (signedError || !signed) throw new Error(`Failed to create upload URL: ${signedError?.message ?? 'no URL'}`);
    const { error } = await supabaseAdmin.from(Tables.INTEGRATION_IMPORTS).insert({
      id: importId,
      user_id: req.user!.id,
      connection_id: connection.id,
      storage_path: storagePath,
      original_filename: filename,
      content_type: contentType,
      byte_size: byteSize,
      status: 'awaiting_upload',
    });
    if (error) throw error;
    res.status(201).json({ success: true, data: { importId, storagePath, uploadToken: signed.token, signedUrl: signed.signedUrl } });
  } catch (err) {
    res.status(500).json({ success: false, error: err instanceof Error ? err.message : 'Failed to create import' });
  }
});

integrationsRouter.post('/:providerId/assets', async (req, res) => {
  const provider = INTEGRATION_CATALOG.find((entry) => entry.id === req.params.providerId);
  const providerObjectType = typeof req.body?.providerObjectType === 'string' ? req.body.providerObjectType : '';
  const providerObjectId = typeof req.body?.providerObjectId === 'string' ? req.body.providerObjectId : '';
  const assetRole = typeof req.body?.assetRole === 'string' ? req.body.assetRole : 'original';
  const byteSize = Number(req.body?.byteSize ?? 0);
  const contentType = typeof req.body?.contentType === 'string' ? req.body.contentType : 'application/octet-stream';
  const digest = typeof req.body?.sha256 === 'string' ? req.body.sha256.toLowerCase() : '';
  if (!provider || !providerObjectType || !providerObjectId || !Number.isFinite(byteSize) || byteSize <= 0 || byteSize > 5 * 1024 * 1024 * 1024) {
    res.status(400).json({ success: false, error: 'Invalid source asset request' });
    return;
  }
  if (digest && !/^[a-f0-9]{64}$/.test(digest)) {
    res.status(400).json({ success: false, error: 'A valid SHA-256 digest is required' });
    return;
  }
  try {
    const connection = await ensureConnection(req.user!.id, provider.id, provider.collectionMode);
    const assetId = randomUUID();
    const storagePath = `${req.user!.id}/${provider.id}/${assetId}`;
    const { data: signed, error: signedError } = await supabaseAdmin.storage.from('integration-media').createSignedUploadUrl(storagePath);
    if (signedError || !signed) throw new Error(`Failed to create asset upload URL: ${signedError?.message ?? 'no URL'}`);
    const { error } = await supabaseAdmin.from(Tables.SOURCE_ASSETS).insert({
      id: assetId,
      user_id: req.user!.id,
      connection_id: connection.id,
      provider_object_type: providerObjectType,
      provider_object_id: providerObjectId,
      asset_role: assetRole,
      storage_path: storagePath,
      content_type: contentType,
      byte_size: byteSize,
      sha256: digest || null,
      status: 'awaiting_upload',
    });
    if (error?.code === '23505') {
      res.status(409).json({ success: false, error: 'This source asset has already been uploaded' });
      return;
    }
    if (error) throw error;
    res.status(201).json({ success: true, data: { assetId, signedUrl: signed.signedUrl, uploadToken: signed.token } });
  } catch (err) {
    res.status(500).json({ success: false, error: err instanceof Error ? err.message : 'Failed to create source asset' });
  }
});

integrationsRouter.post('/assets/:assetId/complete', async (req, res) => {
  try {
    const digest = typeof req.body?.sha256 === 'string' ? req.body.sha256.toLowerCase() : '';
    if (!/^[a-f0-9]{64}$/.test(digest)) {
      res.status(400).json({ success: false, error: 'A valid SHA-256 digest is required' });
      return;
    }
    const { data, error } = await supabaseAdmin.from(Tables.SOURCE_ASSETS).update({
      status: 'uploaded',
      uploaded_at: new Date().toISOString(),
      sha256: digest,
    }).eq('id', req.params.assetId).eq('user_id', req.user!.id).select('id').single();
    if (error || !data) {
      res.status(404).json({ success: false, error: 'Source asset not found' });
      return;
    }
    res.json({ success: true });
  } catch (err) {
    res.status(500).json({ success: false, error: err instanceof Error ? err.message : 'Failed to complete source asset' });
  }
});

integrationsRouter.post('/imports/:importId/complete', async (req, res) => {
  try {
    const digest = typeof req.body?.sha256 === 'string' ? req.body.sha256.toLowerCase() : '';
    if (!/^[a-f0-9]{64}$/.test(digest)) {
      res.status(400).json({ success: false, error: 'A valid SHA-256 digest is required' });
      return;
    }
    const { data: importRow, error } = await supabaseAdmin
      .from(Tables.INTEGRATION_IMPORTS)
      .select('id,connection_id,integration_connections(provider_id)')
      .eq('id', req.params.importId)
      .eq('user_id', req.user!.id)
      .single();
    if (error || !importRow) {
      res.status(404).json({ success: false, error: 'Import not found' });
      return;
    }
    const { error: updateError } = await supabaseAdmin.from(Tables.INTEGRATION_IMPORTS).update({
      status: 'uploaded',
      uploaded_at: new Date().toISOString(),
      sha256: digest,
    }).eq('id', importRow.id);
    if (updateError?.code === '23505') {
      res.status(409).json({ success: false, error: 'This archive has already been imported for this source' });
      return;
    }
    if (updateError) throw updateError;
    const relation = importRow.integration_connections as unknown as { provider_id: string } | { provider_id: string }[];
    const providerId = Array.isArray(relation) ? relation[0]?.provider_id : relation.provider_id;
    const job = await queueAgentIntegrationImport({
      userId: req.user!.id,
      providerId,
      importId: importRow.id,
      idempotencyKey: `archive:${importRow.id}`,
    });
    res.status(202).json({ success: true, data: job });
  } catch (err) {
    res.status(500).json({ success: false, error: err instanceof Error ? err.message : 'Failed to queue import' });
  }
});

integrationsRouter.post('/:providerId/connect/start', async (req, res) => {
  try {
    const blocked = blockedBundleMembers(req.user!.id);
    // Asking for a switched-off member by name is refused, the same as the v2 door, not turned into a Calendar/Docs/YouTube connect.
    if (blocked.includes(req.params.providerId)) throw new Error(`${req.params.providerId} is not available`);
    const provider = withoutMembers(getOAuthProvider(req.params.providerId), blocked);
    const state = base64url(randomBytes(32));
    const verifier = base64url(randomBytes(64));
    const challenge = base64url(createHash('sha256').update(verifier).digest());
    const redirectUri = `${config.integrations.oauthCallbackBaseUrl.replace(/\/+$/, '')}/integrations/${provider.id}/connect/callback`;
    const { error } = await supabaseAdmin.from(Tables.INTEGRATION_OAUTH_STATES).insert({
      user_id: req.user!.id,
      provider_id: provider.id,
      state_hash: sha256(state),
      code_verifier: verifier,
      redirect_uri: redirectUri,
      expires_at: new Date(Date.now() + 10 * 60_000).toISOString(),
    });
    if (error) throw error;
    const url = buildOAuthAuthorizationUrl(provider, { redirectUri, state, codeChallenge: challenge });
    res.json({ success: true, data: { authorizationUrl: url.toString() } });
  } catch (err) {
    res.status(400).json({
      success: false,
      error: err instanceof Error ? err.message : 'Could not start OAuth connection',
      readiness: getOAuthProviderReadiness(req.params.providerId),
    });
  }
});

integrationsRouter.post('/connections/:connectionId/sync', async (req, res) => {
  try {
    const { data, error } = await supabaseAdmin.from(Tables.INTEGRATION_CONNECTIONS)
      .select('id').eq('id', req.params.connectionId).eq('user_id', req.user!.id).single();
    if (error || !data) {
      res.status(404).json({ success: false, error: 'Connection not found' });
      return;
    }
    const job = await requestAgentIntegrationSync(data.id, req.user!.id);
    res.status(202).json({ success: true, data: job });
  } catch (err) {
    res.status(500).json({ success: false, error: err instanceof Error ? err.message : 'Failed to queue sync' });
  }
});

integrationsRouter.post('/connections/:connectionId/reconnect', async (req, res) => {
  try {
    const { error } = await supabaseAdmin.from(Tables.INTEGRATION_CONNECTIONS).update({
      status: 'action_required',
      disconnected_at: null,
    }).eq('id', req.params.connectionId).eq('user_id', req.user!.id);
    if (error) throw error;
    const job = await requestAgentIntegrationSync(req.params.connectionId, req.user!.id);
    res.status(202).json({ success: true, data: job });
  } catch (err) {
    res.status(500).json({ success: false, error: err instanceof Error ? err.message : 'Failed to reconnect' });
  }
});

integrationsRouter.delete('/connections/:connectionId/data', async (req, res) => {
  try {
    const { data, error } = await supabaseAdmin.from(Tables.INTEGRATION_CONNECTIONS)
      .select('id').eq('id', req.params.connectionId).eq('user_id', req.user!.id).single();
    if (error || !data) {
      res.status(404).json({ success: false, error: 'Connection not found' });
      return;
    }
    const job = await requestAgentIntegrationDataDeletion(data.id, req.user!.id);
    res.status(202).json({ success: true, data: job });
  } catch (err) {
    res.status(500).json({ success: false, error: err instanceof Error ? err.message : 'Failed to queue data deletion' });
  }
});

/** What the OAuth return reaches outside itself; the live router passes the real ones, a test its own. */
export interface OauthCallbackDeps {
  db: ConnectionsDb;
  fetch: typeof fetch;
  storeCredentials: typeof storeAgentIntegrationCredentials;
  requestSync: typeof requestAgentIntegrationSync;
}

/**
 * `GET /integrations/:providerId/connect/callback`: the provider sends the person back here with a
 * code. The code is exchanged, every member the person granted gets its connection, its credentials
 * and its first read, and the app is opened with `status=syncing` (at least one member connected) or
 * `status=error` (none did).
 */
export function createOauthCallbackRouter(deps: OauthCallbackDeps): Router {
  const router = Router();
  router.get('/:providerId/connect/callback', async (req, res) => {
    const state = typeof req.query.state === 'string' ? req.query.state : '';
    const code = typeof req.query.code === 'string' ? req.query.code : '';
    if (!state || !code) {
      res.status(400).send('Missing OAuth state or code');
      return;
    }
    try {
      const provider = getOAuthProvider(req.params.providerId);
      const { data: oauthState, error } = await deps.db
        .from(Tables.INTEGRATION_OAUTH_STATES)
        .select('*')
        .eq('state_hash', sha256(state))
        .eq('provider_id', provider.id)
        .is('consumed_at', null)
        .gt('expires_at', new Date().toISOString())
        .single();
      if (error || !oauthState) {
        res.status(400).send('OAuth state is invalid or expired');
        return;
      }

      const { headers: tokenHeaders, body } = buildOAuthTokenRequest(provider, {
        code,
        redirectUri: oauthState.redirect_uri,
        codeVerifier: oauthState.code_verifier,
      });
      const tokenResponse = await deps.fetch(provider.tokenUrl, {
        method: 'POST',
        headers: tokenHeaders,
        body,
      });
      const tokens = await tokenResponse.json() as Record<string, unknown>;
      if (!tokenResponse.ok) throw new Error(`Provider token exchange failed (${tokenResponse.status})`);

      // The code is spent the moment Google accepts it, regardless of what we do
      // next — mark the state consumed now so a downstream failure below can't
      // strand it un-consumed with an authorization code that's already dead.
      // Note this trades away automatic recovery: POST /connections/:id/reconnect
      // only re-triggers a sync, it does not re-store credentials, so a member
      // whose storeAgentIntegrationCredentials call fails below stays without
      // credentials until the user runs the connect flow again from the start.
      await deps.db.from(Tables.INTEGRATION_OAUTH_STATES).update({ consumed_at: new Date().toISOString() }).eq('id', oauthState.id);

      const expiresIn = typeof tokens.expires_in === 'number' ? tokens.expires_in : null;
      const expiresAt = expiresIn !== null ? new Date(Date.now() + expiresIn * 1000).toISOString() : undefined;

      // A bundled provider (one consent screen, one token) fans out into a
      // connection per member; other providers just cover themselves. Members
      // are independent rows with no shared state, so they run concurrently.
      //
      // B70 (16 Nov): only the members the person granted get a connection (Google lets each permission be
      // unticked), and one member failing no longer fails the whole return: the others are connected and
      // the app's list shows each row as it is. The return is an error only when no member connected.
      //
      // A member on its own switch (Gmail, while Google verification is pending) connects only for a
      // user the switch covers, even when Google hands back its scope.
      const blocked = blockedBundleMembers(oauthState.user_id);
      const granted = grantedMemberIds(provider, tokens.scope);
      const held = granted.filter((memberId) => blocked.includes(memberId));
      const memberProviderIds = granted.filter((memberId) => !blocked.includes(memberId));
      const settled = await Promise.allSettled(memberProviderIds.map(async (memberId) => {
        const connection = await ensureConnection(oauthState.user_id, memberId, 'oauth_api', 'action_required', deps.db);
        try {
          await deps.storeCredentials(connection.id, {
            userId: oauthState.user_id,
            credentials: tokens,
            expiresAt,
            metadata: { scopes: provider.scopes },
          });
          await deps.requestSync(connection.id, oauthState.user_id);
        } catch (err) {
          // No row is left saying "action_required" with nothing queued (see undoFailedMember).
          await undoFailedMember(deps.db, connection, memberId);
          throw err;
        }
      }));
      const failed = settled.flatMap((result, i) => (result.status === 'rejected' ? [memberProviderIds[i]!] : []));
      const skipped = (provider.memberProviderIds ?? []).filter((memberId) => !granted.includes(memberId));
      // Provider ids only: never the token, the scope list or an error's text.
      if (failed.length > 0) console.error(`[integrations] OAuth callback: ${failed.length} of ${memberProviderIds.length} members failed: ${failed.join(',')}`);
      if (skipped.length > 0) console.warn(`[integrations] OAuth callback: not granted, left unconnected: ${skipped.join(',')}`);
      if (held.length > 0) console.warn(`[integrations] OAuth callback: not switched on for this user, left unconnected: ${held.join(',')}`);
      if (failed.length === memberProviderIds.length) throw new Error(memberProviderIds.length === 0 ? (held.length > 0 ? 'Only switched-off members were granted' : 'No requested permission was granted') : 'Every member failed to connect');

      const redirect = new URL(config.integrations.appRedirectUrl);
      redirect.searchParams.set('provider', provider.id);
      redirect.searchParams.set('status', 'syncing');
      res.redirect(redirect.toString());
    } catch (err) {
      console.error('[integrations] OAuth callback failed:', err instanceof Error ? err.message : err);
      const redirect = new URL(config.integrations.appRedirectUrl);
      redirect.searchParams.set('provider', req.params.providerId);
      redirect.searchParams.set('status', 'error');
      res.redirect(redirect.toString());
    }
  });
  return router;
}

export const integrationOauthCallbackRouter = createOauthCallbackRouter({
  db: supabaseAdmin,
  fetch: (input, init) => fetch(input, init),
  storeCredentials: storeAgentIntegrationCredentials,
  requestSync: requestAgentIntegrationSync,
});
