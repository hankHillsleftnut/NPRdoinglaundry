import type { Portrait } from './portrait-map.js';

/**
 * The portrait cache (BE5.know; contract 05 §4: "the door caches it per user
 * for 1 hour"). In memory, per process: Render runs one instance of this
 * server, so one cache is the cache. Bounded: at most 500 users, the least
 * recently written dropped first, so memory can't grow with the user table.
 * The clock is injected (`ctx.now`), never read here.
 *
 * `forgetPortrait(userId)` is for the doors that change what the portrait
 * says: the corrections doors (BE1.7) call it after the brain applies a
 * correction; BE5.node's verdict, BR.forget's door and BE1.5b's delete call it
 * in their own bites. A stale line otherwise lives for up to an hour (scope
 * "Risks").
 *
 * A read of the brain takes up to 10 s. A forget that lands while one is in
 * flight must not be undone when that read's (pre-change) answer is cached
 * afterwards: the door takes a per-user `ticket` before the brain call and
 * hands it to `set`, which does nothing unless it still equals the user's
 * generation. Generations come from one global counter that only goes up:
 * `forget` gives the user the next number, so a user's generation never
 * repeats and never goes back to 0. They are never reset or dropped when
 * entries are pruned (a ticket may still be in flight for a pruned user). The
 * map holds only users who were forgotten (36-byte keys, one number each).
 */
export const PORTRAIT_TTL_MS = 60 * 60 * 1000;
export const PORTRAIT_CACHE_CAP = 500;

export class PortraitCache {
  private readonly entries = new Map<string, { portrait: Portrait; at: number }>();
  /** Per forgotten user: the global counter value at their last forget. Absent is 0; every forget is above 0. */
  private readonly generations = new Map<string, number>();
  private globalGen = 0;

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

  /** Take before reading the brain; a `forget` of this user in between makes the matching `set` a no-op. */
  ticket(userId: string): number {
    return this.generations.get(userId) ?? 0;
  }

  /**
   * Keep the portrait, unless `ticket` (taken before the read that produced it)
   * is older than the user's generation: then a forget landed during the read
   * and what we hold may predate the change, so nothing is kept.
   */
  set(userId: string, portrait: Portrait, now: number, ticket: number = this.ticket(userId)): void {
    if (ticket !== this.ticket(userId)) return;
    // Re-insert so Map order is write order: the oldest write is the first key.
    this.entries.delete(userId);
    this.entries.set(userId, { portrait, at: now });
    while (this.entries.size > this.cap) {
      const oldest = this.entries.keys().next().value;
      if (oldest === undefined) break;
      // Only the entry goes; the generation stays, or a stale ticket would be accepted again.
      this.entries.delete(oldest);
    }
  }

  forget(userId: string): void {
    this.entries.delete(userId);
    this.generations.set(userId, ++this.globalGen);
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
