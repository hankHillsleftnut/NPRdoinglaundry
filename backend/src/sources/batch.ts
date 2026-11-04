import { createHash } from 'node:crypto';
import { z } from 'zod';
import { Source } from './map.js';

/** One reading, field for field the brain's `sourceItemSchema`, with the door's own cap on the text. */
export const SourceItemIn = z.object({
  providerObjectType: z.string().min(1).max(200),
  providerObjectId: z.string().min(1).max(1000),
  payload: z.record(z.unknown()),
  canonicalType: z.string().min(1).max(200),
  canonicalText: z.string().min(1).max(30_000),
  normalizedData: z.record(z.unknown()).default({}),
  occurredAt: z.string().datetime().optional(),
  analysisEligible: z.boolean().default(true),
  providerCreatedAt: z.string().datetime().optional(),
  providerUpdatedAt: z.string().datetime().optional(),
  parserVersion: z.string().min(1).max(100),
  normalizerVersion: z.string().min(1).max(100),
  contentType: z.string().min(1).max(200),
  metadata: z.record(z.unknown()).default({}),
}).strict();
export type SourceItemIn = z.infer<typeof SourceItemIn>;

/** The body of `POST /v2/sources/:id/batches`. No userId, providerId or key: the door knows those. */
export const DeviceBatchIn = z.object({
  runType: z.enum(['initial_backfill', 'incremental_sync']),
  cursorBefore: z.record(z.unknown()).optional(),
  cursorAfter: z.record(z.unknown()).optional(),
  items: z.array(SourceItemIn).min(1).max(100),
}).strict();
export type DeviceBatchIn = z.infer<typeof DeviceBatchIn>;

export const ConnectedIn = z.object({ granted: z.literal(true) }).strict();

export const BatchResponse = z.object({ source: Source, queued: z.object({ items: z.number().int().min(1) }).strict() }).strict();
export const ConnectedResponse = z.object({ source: Source }).strict();

/** JSON with object keys sorted at every level, so the same batch hashes the same however the client ordered keys. */
function canonical(value: unknown): string {
  if (Array.isArray(value)) return `[${value.map(canonical).join(',')}]`;
  if (value && typeof value === 'object') {
    const entries = Object.entries(value as Record<string, unknown>).filter(([, v]) => v !== undefined).sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));
    return `{${entries.map(([k, v]) => `${JSON.stringify(k)}:${canonical(v)}`).join(',')}}`;
  }
  return JSON.stringify(value);
}

/** The brain's job key: the app's key plus 16 hex of the body, so a changed body under a reused key is a new job, never a silent drop. */
export function brainKey(key: string, body: DeviceBatchIn): string {
  return `v2:${key}:${createHash('sha256').update(canonical(body)).digest('hex').slice(0, 16)}`;
}

const item = (i: SourceItemIn): SourceItemIn => ({
  providerObjectType: i.providerObjectType, providerObjectId: i.providerObjectId, payload: i.payload,
  canonicalType: i.canonicalType, canonicalText: i.canonicalText, normalizedData: i.normalizedData,
  ...(i.occurredAt === undefined ? {} : { occurredAt: i.occurredAt }),
  analysisEligible: i.analysisEligible,
  ...(i.providerCreatedAt === undefined ? {} : { providerCreatedAt: i.providerCreatedAt }),
  ...(i.providerUpdatedAt === undefined ? {} : { providerUpdatedAt: i.providerUpdatedAt }),
  parserVersion: i.parserVersion, normalizerVersion: i.normalizerVersion, contentType: i.contentType, metadata: i.metadata,
});

/** What the brain's enqueue route receives. Built field by field: nothing the schema did not name is copied. */
export function toBrainBatch(userId: string, providerId: string, key: string, body: DeviceBatchIn) {
  return {
    userId, providerId, collectionMode: 'native_ios' as const, runType: body.runType,
    ...(body.cursorBefore === undefined ? {} : { cursorBefore: body.cursorBefore }),
    ...(body.cursorAfter === undefined ? {} : { cursorAfter: body.cursorAfter }),
    items: body.items.map(item),
    idempotencyKey: brainKey(key, body),
  };
}
