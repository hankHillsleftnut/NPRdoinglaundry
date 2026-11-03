import type { Portrait } from './portrait-map.js';

/**
 * The portrait cache (BE5.know; contract 05 §4: "the door caches it per user
 * for 1 hour"). In memory, per process: Render runs one instance of this
 * server, so one cache is the cache. Bounded: at most 500 users, the least
 * recently written dropped first, so memory can't grow with the user table.
 * The clock is injected (`ctx.now`), never read here.
 *
 * `forgetPortrait(userId)` is for the doors that change what the portrait
 * says (BE1.7's corrections, BE5.node's verdict, BR.forget's door): they call
 * it in their own bites; nothing calls it here. A stale line otherwise lives
 * for up to an hour (scope "Risks").
 */
export const PORTRAIT_TTL_MS = 60 * 60 * 1000;
export const PORTRAIT_CACHE_CAP = 500;

export class PortraitCache {
  private readonly entries = new Map<string, { portrait: Portrait; at: number }>();

  constructor(private readonly ttlMs = PORTRAIT_TTL_MS, private readonly cap = PORTRAIT_CACHE_CAP) {}

  /** The user's portrait when it was set less than the TTL ago, else nothing (and the stale entry is gone). */
  get(userId: string, now: number): Portrait | undefined {
    const hit = this.entries.get(userId);
    if (!hit) return undefined;
    if (now - hit.at >= this.ttlMs || now < hit.at) {
      this.entries.delete(userId);
      return undefined;
    }
    return hit.portrait;
  }

  set(userId: string, portrait: Portrait, now: number): void {
    // Re-insert so Map order is write order: the oldest write is the first key.
    this.entries.delete(userId);
    this.entries.set(userId, { portrait, at: now });
    while (this.entries.size > this.cap) {
      const oldest = this.entries.keys().next().value;
      if (oldest === undefined) break;
      this.entries.delete(oldest);
    }
  }

  forget(userId: string): void {
    this.entries.delete(userId);
  }

  get size(): number {
    return this.entries.size;
  }
}

/** The process's one cache; the door uses it unless its deps hand it another (tests). */
export const portraitCache = new PortraitCache();

/** Drop a person's cached portrait, so the next read asks the brain again. */
export function forgetPortrait(userId: string): void {
  portraitCache.forget(userId);
}
