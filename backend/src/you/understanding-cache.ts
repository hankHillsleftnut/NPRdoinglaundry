import type { Understanding } from './understanding-map.js';

/**
 * Contract 05 §7: five minutes per user, in memory in one process (one server
 * instance). At most 500 users, oldest write dropped first. The clock comes
 * from ctx.now. A forget during a read can be undone by that read's answer;
 * the verdict, corrections and delete doors call forgetUnderstanding in their bites.
 */
export const UNDERSTANDING_TTL_MS = 5 * 60 * 1000;
export const UNDERSTANDING_CACHE_CAP = 500;

export class UnderstandingCache {
  private readonly entries = new Map<string, { understanding: Understanding; at: number }>();

  get(userId: string, now: number): Understanding | undefined {
    const hit = this.entries.get(userId);
    if (!hit) return undefined;
    if (now < hit.at || now - hit.at >= UNDERSTANDING_TTL_MS) {
      this.entries.delete(userId);
      return undefined;
    }
    return hit.understanding;
  }

  set(userId: string, understanding: Understanding, now: number): void {
    this.entries.delete(userId);
    this.entries.set(userId, { understanding, at: now });
    while (this.entries.size > UNDERSTANDING_CACHE_CAP) {
      const oldest = this.entries.keys().next().value;
      if (oldest === undefined) break;
      this.entries.delete(oldest);
    }
  }

  forget(userId: string): void { this.entries.delete(userId); }
  clear(): void { this.entries.clear(); }
}

export const understandingCache = new UnderstandingCache();
export const forgetUnderstanding = (userId: string): void => understandingCache.forget(userId);
