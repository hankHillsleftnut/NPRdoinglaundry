import type { Router } from 'express';
import { z } from 'zod';
import type { DoorFactory } from '../doors/door.js';
import type { OnboardingStore } from '../onboarding/store.js';
import { INTEGRATION_CATALOG } from '../services/integration-catalog.js';
import { sourceStatus } from './map.js';
import type { SourceStore } from './store.js';

export const KNOWS_YOU_LEVELS = {
  better: { sources: 1, answers: 3 },
  well: { sources: 3, answers: 7 },
} as const;

export function knowsYouLevel(connectedSources: number, answers: number): 'little' | 'better' | 'well' {
  if (connectedSources >= KNOWS_YOU_LEVELS.well.sources && answers >= KNOWS_YOU_LEVELS.well.answers) return 'well';
  if (connectedSources >= KNOWS_YOU_LEVELS.better.sources || answers >= KNOWS_YOU_LEVELS.better.answers) return 'better';
  return 'little';
}

export const KnowsYouResponse = z.object({
  level: z.enum(['little', 'better', 'well']),
  connectedSources: z.number().int().nonnegative(),
  answers: z.number().int().nonnegative(),
}).strict();

export function mountKnowsYouDoor(router: Router, door: DoorFactory, deps: {
  sources: SourceStore; onboarding: Pick<OnboardingStore, 'latestAnswers'>;
}): void {
  router.get('/knows-you', door({
    name: 'knows-you', bucket: 'read', request: z.object({}).strict(),
    call: async (ctx) => {
      const connections = await deps.sources.connections(ctx.userId);
      const connectedSources = INTEGRATION_CATALOG.filter((entry) => {
        const status = sourceStatus(entry, connections.find((c) => c.provider_id === entry.id) ?? null, undefined, undefined, false, ctx.now);
        return status === 'connected' || status === 'syncing';
      }).length;
      const answers = (await deps.onboarding.latestAnswers(ctx.userId))
        .filter((answer) => answer.given !== 'skipped' && answer.text.trim() !== '').length;
      return KnowsYouResponse.parse({ level: knowsYouLevel(connectedSources, answers), connectedSources, answers });
    },
    map: (r) => r,
    // The shared logger keeps only its closed count fields (log.ts stays closed): the connected count; level and answers are not logged.
    logCounts: (r) => ({ connected: r.connectedSources }),
  }));
}
