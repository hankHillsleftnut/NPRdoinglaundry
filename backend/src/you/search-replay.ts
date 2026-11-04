import type { Search } from './search-map.js';

/**
 * The search replay (BE5.ask; contract 05 §6: "the door keeps the result in
 * memory for 10 minutes per user and key"). In memory, ONE PROCESS: Render runs
 * one instance of this server, so one map is the map; a second instance would
 * not share it (a retry landing there would pay again). At most 20 keys per
 * user, the oldest dropped first. The clock is injected (`ctx.now`).
 */
export const SEARCH_REPLAY_TTL_MS = 10 * 60 * 1000;
export const SEARCH_REPLAY_KEYS_PER_USER = 20;

export class SearchReplay {
  /** user -> key -> answer, inserted oldest first (Map keeps insertion order). */
  private readonly byUser = new Map<string, Map<string, { search: Search; at: number }>>();

  constructor(private readonly ttlMs = SEARCH_REPLAY_TTL_MS, private readonly cap = SEARCH_REPLAY_KEYS_PER_USER) {}

  get(userId: string, key: string, now: number): Search | undefined {
    const keys = this.byUser.get(userId);
    const hit = keys?.get(key);
    if (!keys || !hit) return undefined;
    if (now - hit.at >= this.ttlMs || now < hit.at) {
      keys.delete(key);
      if (keys.size === 0) this.byUser.delete(userId);
      return undefined;
    }
    return hit.search;
  }

  set(userId: string, key: string, search: Search, now: number): void {
    let keys = this.byUser.get(userId);
    if (!keys) this.byUser.set(userId, (keys = new Map()));
    keys.delete(key);
    keys.set(key, { search, at: now });
    while (keys.size > this.cap) keys.delete(keys.keys().next().value as string);
  }

  clear(): void {
    this.byUser.clear();
  }
}

export const searchReplay = new SearchReplay();
