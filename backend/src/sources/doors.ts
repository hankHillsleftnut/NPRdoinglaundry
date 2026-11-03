import type { Router } from 'express';
import { z } from 'zod';
import type { DoorFactory } from '../doors/door.js';
import { INTEGRATION_CATALOG } from '../services/integration-catalog.js';
import type { SourceStore } from './store.js';
import { order, SourcesResponse, toSource } from './map.js';

export interface SourceDoorDeps { sources: SourceStore }

export function mountSourceDoors(router: Router, door: DoorFactory, deps: SourceDoorDeps): void {
  router.get('/sources', door({
    name: 'sources.list', bucket: 'read', request: z.object({}).strict(),
    call: async (ctx) => {
      const connections = await deps.sources.connections(ctx.userId);
      return SourcesResponse.parse({ sources: order(INTEGRATION_CATALOG.map((entry) => toSource(entry, connections.find((c) => c.provider_id === entry.id) ?? null, ctx.timeZone ?? 'UTC'))) });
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
}
