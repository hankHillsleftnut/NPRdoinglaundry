import type { SupabaseClient } from '@supabase/supabase-js';
import { DoorError } from '../doors/errors.js';
import { INTEGRATION_CATALOG } from '../services/integration-catalog.js';
import { extensionOf, FILE_SOURCES, storagePath } from './map.js';

export interface ImportInput { sourceId: string; filename: string; contentType: string; byteSize: number }
export interface ImportRow {
  id: string; user_id: string; connection_id: string; providerId: string;
  storage_path: string; original_filename: string; content_type: string; byte_size: number;
  status: string; sha256: string | null;
}
export type SignUpload = (path: string) => Promise<string>;
export interface ImportStore {
  create(userId: string, id: string, input: ImportInput): Promise<{ row: ImportRow; replayed: boolean; uploadUrl: string }>;
  find(userId: string, id: string): Promise<ImportRow | null>;
  markUploaded(userId: string, id: string, sha256: string, now: number): Promise<ImportRow>;
  findByDigest(userId: string, connectionId: string, sha256: string): Promise<ImportRow | null>;
}
interface Result { data: unknown; error: { code?: string } | null }
export interface ImportQuery extends PromiseLike<Result> {
  eq(column: string, value: unknown): ImportQuery;
  in(column: string, values: string[]): ImportQuery;
  select(columns: string): ImportQuery;
  maybeSingle(): PromiseLike<Result>;
}
export interface ImportDbClient {
  from(table: string): {
    select(columns: string): ImportQuery;
    insert(values: Record<string, unknown>): ImportQuery;
    upsert(values: Record<string, unknown>, options: { onConflict: string; ignoreDuplicates: boolean }): ImportQuery;
    update(values: Record<string, unknown>): ImportQuery;
  };
}
const COLUMNS = 'id,user_id,connection_id,storage_path,original_filename,content_type,byte_size,status,sha256';
function checked(result: Result): Record<string, unknown> | null {
  if (result.error) throw new Error('imports database operation failed');
  return result.data as Record<string, unknown> | null;
}

export function supabaseImportStore(db: ImportDbClient, signUpload: SignUpload): ImportStore {
  async function mapped(raw: Record<string, unknown> | null, userId: string): Promise<ImportRow | null> {
    if (!raw) return null;
    const connection = checked(await db.from('integration_connections').select('provider_id').eq('id', raw.connection_id).eq('user_id', userId).maybeSingle());
    if (!connection) throw new Error('imports connection missing');
    return { ...raw, providerId: String(connection.provider_id), byte_size: Number(raw.byte_size) } as ImportRow;
  }
  const store: ImportStore = {
    async find(userId, id) {
      return mapped(checked(await db.from('integration_imports').select(COLUMNS).eq('id', id).eq('user_id', userId).maybeSingle()), userId);
    },
    async findByDigest(userId, connectionId, sha256) {
      return mapped(checked(await db.from('integration_imports').select(COLUMNS).eq('user_id', userId).eq('connection_id', connectionId).eq('sha256', sha256).maybeSingle()), userId);
    },
    async create(userId, id, input) {
      if (!FILE_SOURCES.has(input.sourceId)) throw new DoorError('not_found');
      const path = storagePath(userId, input.sourceId, id, extensionOf(input.filename));
      const replay = async (row: ImportRow | null) => {
        if (!row || row.providerId !== input.sourceId || row.original_filename !== input.filename || row.byte_size !== input.byteSize || row.content_type !== input.contentType) throw new DoorError('idempotency_mismatch');
        return { row, replayed: true, uploadUrl: await signUpload(row.storage_path) };
      };
      const existing = await store.find(userId, id);
      if (existing) return replay(existing);
      // Ignore conflicts so a YouTube OAuth connection keeps its mode and status.
      checked(await db.from('integration_connections').upsert({
        user_id: userId, provider_id: input.sourceId,
        collection_mode: INTEGRATION_CATALOG.find((p) => p.id === input.sourceId)!.collectionMode,
        status: 'connected', disconnected_at: null,
      }, { onConflict: 'user_id,provider_id', ignoreDuplicates: true }));
      const connection = checked(await db.from('integration_connections').update({ disconnected_at: null }).eq('user_id', userId).eq('provider_id', input.sourceId).select('id').maybeSingle());
      if (!connection) throw new Error('imports connection missing');
      const inserted = await db.from('integration_imports').insert({
        id, user_id: userId, connection_id: connection.id, storage_path: path,
        original_filename: input.filename, content_type: input.contentType, byte_size: input.byteSize, status: 'awaiting_upload',
      }).select(COLUMNS).maybeSingle();
      if (inserted.error?.code === '23505') return replay(await store.find(userId, id));
      const row = await mapped(checked(inserted), userId);
      if (!row) throw new Error('imports insert missing');
      return { row, replayed: false, uploadUrl: await signUpload(row.storage_path) };
    },
    async markUploaded(userId, id, sha256, now) {
      const row = await store.find(userId, id);
      if (!row) throw new DoorError('not_found');
      if (!['awaiting_upload', 'uploaded'].includes(row.status)) return row;
      if (row.status === 'uploaded') {
        if (row.sha256 !== sha256) throw new DoorError('invalid_request');
        return row;
      }
      const result = await db.from('integration_imports').update({ status: 'uploaded', uploaded_at: new Date(now).toISOString(), sha256 })
        .eq('id', id).eq('user_id', userId).eq('status', 'awaiting_upload').select(COLUMNS).maybeSingle();
      if (result.error?.code === '23505') {
        const duplicate = await store.findByDigest(userId, row.connection_id, sha256);
        if (duplicate) return duplicate;
      }
      const updated = checked(result);
      const latest = updated ? await mapped(updated, userId) : await store.find(userId, id);
      if (!latest) throw new DoorError('not_found');
      if (latest.status === 'uploaded' && latest.sha256 !== sha256) throw new DoorError('invalid_request');
      return latest;
    },
  };
  return store;
}

export function supabaseSignUpload(client: Pick<SupabaseClient, 'storage'>): SignUpload {
  return async (path) => {
    const { data, error } = await client.storage.from('integration-imports').createSignedUploadUrl(path);
    if (error || !data) throw new Error('imports signing failed');
    return data.signedUrl;
  };
}
