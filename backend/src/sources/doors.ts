import type { Router } from 'express';
import { z } from 'zod';
import type { DoorFactory } from '../doors/door.js';
import type { OnboardingStore } from '../onboarding/store.js';
import { INTEGRATION_CATALOG } from '../services/integration-catalog.js';
import type { SourceStore } from './store.js';
import { DoorError } from '../doors/errors.js';
import { BatchResponse, brainKey, ConnectedIn, ConnectedResponse, DeviceBatchIn, toBrainBatch } from './batch.js';
import { order, SourcesResponse, toSource } from './map.js';
import { connectable, connectSource } from './connect.js';
import type { OAuthStateStore } from './oauth-state-store.js';
import { mountKnowsYouDoor } from './knows-you.js';

/** The only sources an on-phone door accepts: offered, read on the phone. An unknown id and a not-yet-offered one are the same answer. */
const onPhone = (id: string) => INTEGRATION_CATALOG.find((e) => e.id === id && e.collectionMode === 'native_ios' && e.availability === 'available');
const IdParam = { id: z.string().max(100) };
const KEY_LENGTH = { min: 8, max: 200 };

export interface SourceDoorDeps { sources: SourceStore; oauthStates?: OAuthStateStore; onboarding: Pick<OnboardingStore, 'latestAnswers'> }

export function mountSourceDoors(router: Router, door: DoorFactory, deps: SourceDoorDeps): void {
  mountKnowsYouDoor(router, door, deps);
  router.post('/sources/:id/connect', (req, res, next) => door({
    name: 'sources.connect', bucket: 'write',
    // Path params are merged over the body by the kit; also reject a body-supplied id.
    request: z.object({ id: z.string() }).strict().refine(() => z.object({}).strict().safeParse(req.body ?? {}).success),
    call: (ctx, req) => connectSource(req.id, ctx.userId, ctx.now, deps.oauthStates),
    map: (r) => r,
  })(req, res, next));
  router.get('/sources', door({
    name: 'sources.list', bucket: 'read', request: z.object({}).strict(),
    call: async (ctx) => {
      const connections = await deps.sources.connections(ctx.userId);
      return SourcesResponse.parse({ sources: order(INTEGRATION_CATALOG.map((entry) => toSource(entry, connections.find((c) => c.provider_id === entry.id) ?? null, ctx.timeZone ?? 'UTC', connectable(entry.id, ctx.userId), ctx.now))) });
    },
    map: (r) => r,
    logCounts: (r) => ({
      sources: r.sources.length,
      connected: r.sources.filter((s) => s.status === 'connected').length,
      needsYou: r.sources.filter((s) => s.status === 'needsYou').length,
      syncing: r.sources.filter((s) => s.status === 'syncing').length,
      unknownStatus: r.sources.filter((s) => s.status === 'unknown').length,
    }),
  }));

  // The batch door: a day of Health readings to the brain's queue. Counts only in the log (events, syncing).
  router.post('/sources/:id/batches', door({
    name: 'sources.batches', bucket: 'write', request: DeviceBatchIn.extend(IdParam),
    owns: async (_ctx, req) => onPhone(req.id) !== undefined,
    call: async (ctx, req) => {
      const key = ctx.idempotencyKey;
      if (key === null || key.length < KEY_LENGTH.min || key.length > KEY_LENGTH.max) throw new DoorError('invalid_request');
      const { id, ...body } = req;
      const batch = toBrainBatch(ctx.userId, id, key, body);
      const replayed = await deps.sources.jobByKey(ctx.userId, id, batch.idempotencyKey);
      await ctx.agent.post('/integrations/enqueue-device-batch', batch, { timeoutMs: 30_000, retry: 'none' });
      const connection = (await deps.sources.connections(ctx.userId)).find((c) => c.provider_id === id) ?? null;
      return { source: toSource(onPhone(id)!, connection, ctx.timeZone ?? 'UTC', false, ctx.now), items: body.items.length, replayed };
    },
    map: (r) => BatchResponse.parse({ source: r.source, queued: { items: r.items } }),
    status: (r) => (r.replayed ? 200 : 202),
    logCounts: (r) => ({ events: r.items, syncing: r.source.status === 'syncing' ? 1 : 0 }),
  }));

  // The on-phone half of connect: iOS said yes, so the row reads connected.
  router.post('/sources/:id/connected', door({
    name: 'sources.connected', bucket: 'write', request: ConnectedIn.extend(IdParam),
    owns: async (_ctx, req) => onPhone(req.id) !== undefined,
    call: async (ctx, req) => {
      await deps.sources.markConnected(ctx.userId, req.id, new Date(ctx.now).toISOString());
      const connection = (await deps.sources.connections(ctx.userId)).find((c) => c.provider_id === req.id) ?? null;
      return toSource(onPhone(req.id)!, connection, ctx.timeZone ?? 'UTC', false, ctx.now);
    },
    map: (source) => ConnectedResponse.parse({ source }),
    logCounts: (source) => ({ connected: source.status === 'connected' ? 1 : 0 }),
  }));
}
