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
 * afterwards: the door takes a per-user `ticket` before the brain call, hands
 * it to `set`, which does nothing unless it still equals the user's
 * generation, and `release`s it when the read ends (answer or error).
 * Generations come from one global counter that only goes up, so a user's
 * generation never repeats. A generation is kept only while that user has a
 * read in flight (it is what refuses those reads' tickets) and dropped when
 * the last one is released; a forget with no read in flight records nothing.
 * No ticket can then be older than the user's (absent, 0) generation, because
 * every ticket outstanding at a forget belongs to a read still counted. Both
 * maps hold only users with a read in flight: bounded by concurrency, never
 * by how many people ever corrected something. Entries pruned by the cap
 * never touch either map.
 */
export const PORTRAIT_TTL_MS = 60 * 60 * 1000;
export const PORTRAIT_CACHE_CAP = 500;

export class PortraitCache {
  private readonly entries = new Map<string, { portrait: Portrait; at: number }>();
  /** Per user forgotten while a read was in flight: the global counter value at that forget. Absent is 0; every forget is above 0. */
  private readonly generations = new Map<string, number>();
  /** Per user: reads holding a ticket that is not released yet. Absent is 0. */
  private readonly inFlight = new Map<string, number>();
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

  /**
   * Take before reading the brain; a `forget` of this user in between makes the
   * matching `set` a no-op. Every ticket must be `release`d once its read ends
   * (the door does it in `finally`).
   */
  ticket(userId: string): number {
    this.inFlight.set(userId, (this.inFlight.get(userId) ?? 0) + 1);
    return this.generation(userId);
  }

  /** The read that took a ticket is over; the user's last one drops their generation. */
  release(userId: string): void {
    const n = (this.inFlight.get(userId) ?? 0) - 1;
    if (n > 0) {
      this.inFlight.set(userId, n);
      return;
    }
    this.inFlight.delete(userId);
    this.generations.delete(userId);
  }

  private generation(userId: string): number {
    return this.generations.get(userId) ?? 0;
  }

  /**
   * Keep the portrait, unless `ticket` (taken before the read that produced it)
   * is older than the user's generation: then a forget landed during the read
   * and what we hold may predate the change, so nothing is kept.
   */
  set(userId: string, portrait: Portrait, now: number, ticket: number = this.generation(userId)): void {
    if (ticket !== this.generation(userId)) return;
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
    // No read in flight holds a ticket for this user, so there is nothing to refuse.
    if (this.inFlight.has(userId)) this.generations.set(userId, ++this.globalGen);
  }

  get size(): number {
    return this.entries.size;
  }

  /** Users whose generation or in-flight count is held (tests: the bound). */
  get tracked(): number {
    return new Set([...this.generations.keys(), ...this.inFlight.keys()]).size;
  }
}

/** The process's one cache: the portrait door reads and fills it, and `forgetPortrait` drops from it. */
export const portraitCache = new PortraitCache();

/** Drop a person's cached portrait, so the next read asks the brain again. */
export function forgetPortrait(userId: string): void {
  portraitCache.forget(userId);
}
