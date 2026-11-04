import type { Router } from 'express';
import { z } from 'zod';
import type { DoorFactory } from '../doors/door.js';
import { DoorError } from '../doors/errors.js';
import { importState } from './map.js';
import type { ImportStore } from './store.js';

export const ImportCreateRequest = z.object({
  sourceId: z.string(), filename: z.string().min(1).max(255), contentType: z.string().min(1).max(200),
  byteSize: z.number().int().min(1).max(1_073_741_824),
}).strict();
export const ImportCompleteRequest = z.object({ sha256: z.string().regex(/^[a-f0-9]{64}$/i).transform((v) => v.toLowerCase()) }).strict();
export const ImportCreateResponse = z.object({ import: z.object({ id: z.string().uuid(), uploadUrl: z.string().url(), expiresAt: z.string().datetime() }).strict() }).strict();
export const ImportStateResponse = z.object({ import: z.object({ id: z.string().uuid(), state: z.enum(['waiting', 'reading', 'read', 'failed', 'unknown']) }).strict() }).strict();
const ById = z.object({ id: z.string().uuid() }).strict();
export interface ImportDoorDeps { imports: ImportStore }

export function mountImportDoors(router: Router, door: DoorFactory, deps: ImportDoorDeps): void {
  router.post('/imports', door({
    name: 'imports.create', bucket: 'write', request: ImportCreateRequest,
    call: async (ctx, input) => {
      const key = z.string().uuid().safeParse(ctx.idempotencyKey);
      if (!key.success) throw new DoorError('invalid_request');
      const result = await deps.imports.create(ctx.userId, key.data, input);
      return { ...result, expiresAt: new Date(ctx.now + 2 * 60 * 60 * 1000).toISOString() };
    },
    map: (r) => ImportCreateResponse.parse({ import: { id: r.row.id, uploadUrl: r.uploadUrl, expiresAt: r.expiresAt } }),
    status: (r) => r.replayed ? 200 : 201,
    logCounts: (r) => ({ sizeBytes: r.row.byte_size }),
  }));
  router.post('/imports/:id/complete', door({
    name: 'imports.complete', bucket: 'write', request: ImportCompleteRequest.extend(ById.shape).strict(),
    owns: async (ctx, input) => (await deps.imports.find(ctx.userId, input.id)) !== null,
    call: async (ctx, input) => {
      const row = await deps.imports.markUploaded(ctx.userId, input.id, input.sha256, ctx.now);
      // A duplicate answers the first archive's state; the brain owns later transitions.
      if (row.id !== input.id || row.status !== 'uploaded') return { import: { id: row.id, state: importState(row.status) }, queued: 0 };
      await ctx.agent.post('/integrations/queue-import', {
        userId: ctx.userId, providerId: row.providerId, importId: row.id, idempotencyKey: `archive:${row.id}`,
      }, { timeoutMs: 30_000, retry: 'none' });
      return { import: { id: row.id, state: 'reading' as const }, queued: 1 };
    },
    map: (r) => ImportStateResponse.parse({ import: r.import }),
    logCounts: (r) => ({ requests: r.queued, unknownStatus: r.import.state === 'unknown' ? 1 : 0 }),
  }));
  router.get('/imports/:id', door({
    name: 'imports.get', bucket: 'read', request: ById,
    owns: async (ctx, input) => (await deps.imports.find(ctx.userId, input.id)) !== null,
    call: async (ctx, input) => {
      const row = await deps.imports.find(ctx.userId, input.id);
      if (!row) throw new DoorError('not_found');
      return { import: { id: row.id, state: importState(row.status) } };
    },
    map: (r) => ImportStateResponse.parse(r),
    logCounts: (r) => ({ unknownStatus: r.import.state === 'unknown' ? 1 : 0 }),
  }));
}
