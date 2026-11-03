import type { AgentDoorClient } from './agent.js';
import { builtAtOf, commitOf, UNKNOWN_BUILD, type BuildInfo } from './build-info.js';

/**
 * Which commit the brain runs (BE.meta-sha, addendum): the brain is a private
 * Render service, so nobody outside can read its `/health`; `GET /v2/meta`
 * carries its `commit` and `builtAt` instead (brain #146 puts them in
 * `/health`). Read with a short timeout, cached for a minute whether it
 * answered or not, and `unknown` on any error: meta never waits on the brain
 * and never fails because of it.
 */
export interface BrainStamp {
  read(): Promise<BuildInfo>;
}

export const BRAIN_STAMP_TIMEOUT_MS = 1500;
export const BRAIN_STAMP_TTL_MS = 60_000;

export function createBrainStamp(deps: { agent: Pick<AgentDoorClient, 'get'>; now: () => number; ttlMs?: number; timeoutMs?: number }): BrainStamp {
  const ttl = deps.ttlMs ?? BRAIN_STAMP_TTL_MS;
  const timeoutMs = deps.timeoutMs ?? BRAIN_STAMP_TIMEOUT_MS;
  let cached: { value: BuildInfo; at: number } | null = null;
  let inFlight: Promise<BuildInfo> | null = null;

  async function fetchOnce(): Promise<BuildInfo> {
    try {
      const health = await deps.agent.get<unknown>('/health', { timeoutMs, retry: 'none' });
      const h = health !== null && typeof health === 'object' ? (health as { commit?: unknown; builtAt?: unknown }) : {};
      return { commit: commitOf(h.commit), builtAt: builtAtOf(h.builtAt) };
    } catch {
      return UNKNOWN_BUILD;
    }
  }

  return {
    async read() {
      const now = deps.now();
      if (cached && now - cached.at < ttl) return cached.value;
      // One read at a time: concurrent meta calls share the same fetch.
      inFlight ??= fetchOnce().then((value) => {
        cached = { value, at: deps.now() };
        inFlight = null;
        return value;
      });
      return inFlight;
    },
  };
}
