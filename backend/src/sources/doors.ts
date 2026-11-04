import type { Router } from 'express';
import { z } from 'zod';
import type { DoorFactory } from '../doors/door.js';
import type { OnboardingStore } from '../onboarding/store.js';
import { INTEGRATION_CATALOG } from '../services/integration-catalog.js';
import type { SourceStore } from './store.js';
import { order, SourcesResponse, toSource } from './map.js';
import { connectable, connectSource } from './connect.js';
import type { OAuthStateStore } from './oauth-state-store.js';
import { mountKnowsYouDoor } from './knows-you.js';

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
      return SourcesResponse.parse({ sources: order(INTEGRATION_CATALOG.map((entry) => toSource(entry, connections.find((c) => c.provider_id === entry.id) ?? null, ctx.timeZone ?? 'UTC', connectable(entry.id)))) });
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
