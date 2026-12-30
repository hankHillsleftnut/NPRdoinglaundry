import type { Router } from 'express';
import { z } from 'zod';
import type { DoorFactory } from '../doors/door.js';
import { DoorError, sendError } from '../doors/errors.js';
import { confirmClaim, type CorrectionDoorDeps } from '../corrections/doors.js';
import { BrainSourceResponse, mapSource } from './source-map.js';
import { BrainClaim, mapNode, VerdictBody, type Node, type VerdictResponse } from './node-map.js';
import { forgetPortrait, portraitCache as cache } from './portrait-cache.js';
import { BrainPortrait, mapPortrait, type Portrait, type PortraitCounts } from './portrait-map.js';
import { forgetUnderstanding, understandingCache } from './understanding-cache.js';
import { BrainUnderstanding, mapUnderstanding, type Understanding } from './understanding-map.js';
import { BrainFound, BrainSearch, entryIds, foundEntryIds, mapFound, mapSearch, type Found, type Search, type SearchCounts } from './search-map.js';
import { searchReplay } from './search-replay.js';
import type { YouStore } from './store.js';

/**
 * The You doors (contract 05). Today:
 *   GET /v2/you/portrait   { portrait }   what Retro knows, as the seven slots (§4; BE5.know)
 *   GET /v2/you/understanding   { understanding }   by area (§7; BE5.understand)
 *   GET /v2/you/sources/:kind/:id   { source }   one owned source, with its real title and kind (§6; BE5.source, Y.source-names)
 *   GET /v2/you/nodes/:kind/:id   { node }   one belief and the evidence under it (§3; BE5.node)
 *   POST /v2/you/claims/:kind/:id/verdict   { confirmed, rejected }   "still true" or "not right" (§3; BE5.node)
 *   POST /v2/you/search    { search }     ask Retro (§6; BE5.ask)
 *   POST /v2/you/search/sources   { found }   the sources found so far, in about a second, while the answer is written (§6; Y.live-steps)
 *
 * The portrait is a read over the brain's `GET /portrait/:userId` (no model
 * call, no store), always under the token's user: the request is the empty
 * strict object, so a client `userId` or any query is `invalid_request`. The
 * mapped portrait is cached per user for an hour (portrait-cache.ts; the
 * corrections doors drop it when the brain applies a correction). The
 * brain's answer carries the person's own words (evidence excerpts): the log
 * line carries the door kit's counts only.
 */
// No cache override: `forgetPortrait` (the corrections doors) drops from the process's one cache, so a second cache would keep a corrected portrait.
export interface YouDoorDeps { store?: YouStore; corrections?: CorrectionDoorDeps }

const Empty = z.object({}).strict();
const AGENT = { timeoutMs: 10_000, retry: 'read' } as const;

const CLAIM_KINDS = z.enum(['fact', 'answer']);
const Path = { kind: CLAIM_KINDS, id: z.string().uuid() };
/** The path fields merged with the body (the kit puts path params over body fields); strict, so a body `userId` is refused. */
const VerdictRequest = z.discriminatedUnion('verdict', [VerdictBody.options[0].extend(Path), VerdictBody.options[1].extend(Path)]);

const NO_COUNTS: PortraitCounts = { sections: 0, lines: 0, evidence: 0, empty: 0, dropped: 0, unknownSlots: 0, unknownVia: 0, unknownSourceKinds: 0, noRef: 0 };

const SearchRequest = z.object({ query: z.string().trim().min(1).max(200), clientSearchId: z.string().uuid() }).strict();
const SEARCH_AGENT = { timeoutMs: 30_000, retry: 'none' } as const; // a retry would pay twice

interface SearchResult { search: Search; counts: SearchCounts; replayed: boolean }
/** The fast list makes no LLM call but pays for one embedding: one try, and short, because the page is already showing staged words if it fails. */
const FOUND_AGENT = { timeoutMs: 8_000, retry: 'none' } as const;
const NO_SEARCH_COUNTS = (search: Search): SearchCounts => ({
  sources: search.sources.length, sentences: search.sentences.length, outcome: search.outcome === 'abstained' ? 'abstained' : 'found',
  reason: search.abstain?.reason ?? '', droppedSentences: 0, droppedSources: 0, unknownSourceKinds: 0, unknownVia: 0, dropped: 0,
});

export function mountYouDoors(router: Router, door: DoorFactory, deps: YouDoorDeps = {}): void {
  const store = (): YouStore => {
    if (!deps.store) throw new Error('you.source: store is not configured');
    return deps.store;
  };
  router.get('/you/understanding', (req, _res, next) => {
    // The kit validates GET queries; this read also refuses client fields in a JSON body.
    if (!Empty.safeParse(req.body ?? {}).success) return next(new DoorError('invalid_request'));
    next();
  }, door({
    name: 'you.understanding',
    bucket: 'read',
    request: Empty,
    call: async (ctx): Promise<{ understanding: Understanding; dropped: number }> => {
      const hit = understandingCache.get(ctx.userId, ctx.now);
      if (hit) return { understanding: hit, dropped: 0 };
      const answer = await ctx.agent.get<unknown>(`/understanding/${ctx.userId}`, AGENT);
      const brain = BrainUnderstanding.safeParse(answer);
      // No upstream content or validation details in the error reported by the kit.
      if (!brain.success) throw new Error();
      const { understanding, counts } = mapUnderstanding(brain.data);
      understandingCache.set(ctx.userId, understanding, ctx.now);
      return { understanding, dropped: counts.dropped };
    },
    map: (r) => ({ understanding: r.understanding }),
    logCounts: (r) => (r.dropped > 0 ? { dropped: r.dropped } : {}),
  }));

  router.get('/you/sources/:kind/:id', door({
    name: 'you.source',
    bucket: 'read',
    request: z.object({ kind: z.enum(['entry', 'saved']), id: z.string().uuid() }).strict(),
    owns: async (ctx, req) => (await store().owner(req.kind, req.id))?.user_id === ctx.userId,
    call: async (ctx, req) => {
      const owner = await store().owner(req.kind, req.id);
      if (!owner || owner.user_id !== ctx.userId) throw new DoorError('not_found');
      const brainKind = req.kind === 'entry' ? 'item' : 'saved';
      const answer = await ctx.agent.get<unknown>(`/search/${ctx.userId}/source/${brainKind}/${req.id}`, AGENT);
      const brain = BrainSourceResponse.safeParse(answer);
      if (!brain.success) throw new Error('you.source: the brain answered an unexpected shape');
      return mapSource(brain.data, req.kind, req.id, { contentType: owner.content_type, storedTitle: owner.title ?? owner.subject });
    },
    map: (r) => r,
    logCounts: (r) => ({ sizeBytes: Buffer.byteLength(r.source.body), ...(r.source.via === 'unknown' ? { dropped: 1 } : {}) }),
  }));
  router.get('/you/nodes/:kind/:id', door({
    name: 'you.node',
    bucket: 'read',
    request: z.object({ kind: CLAIM_KINDS, id: z.string().uuid() }).strict(),
    // No `owns`: the brain answers 404 for another person's id and for a missing one, the same `not_found`.
    call: async (ctx, req): Promise<{ node: Node; dropped: number }> => {
      const answer = await ctx.agent.get<unknown>(`/claims/${ctx.userId}/${req.kind}/${req.id}`, AGENT);
      const brain = BrainClaim.safeParse(answer);
      // No upstream content or validation details in the error the kit reports.
      if (!brain.success) throw new Error('you.node: the brain answered an unexpected shape');
      const { node, counts } = mapNode(brain.data);
      return { node, dropped: counts.dropped };
    },
    map: (r) => ({ node: r.node }),
    logCounts: (r) => (r.dropped > 0 ? { dropped: r.dropped } : {}),
  }));

  router.post('/you/claims/:kind/:id/verdict', (req, res, next) => {
    // Required as on every write door; not stored, because a verdict is the same whenever it is repeated.
    if (!z.string().uuid().safeParse(req.header('Idempotency-Key')).success) {
      sendError(res, new DoorError('invalid_request'));
      return;
    }
    next();
  }, door({
    name: 'you.verdict',
    bucket: 'write',
    request: VerdictRequest,
    call: async (ctx, req): Promise<VerdictResponse> => {
      if (req.verdict === 'notRight') {
        // The corrections door's own path (ownership, already-rejected short-circuit, the brain's /corrections/confirm), not a second copy of it.
        if (!deps.corrections) throw new Error('you.verdict: corrections are not configured');
        await confirmClaim(ctx, deps.corrections, { kind: req.kind, id: req.id, mode: 'wrong', note: req.note });
        forgetPortrait(ctx.userId);
        forgetUnderstanding(ctx.userId);
        return { confirmed: false, rejected: true };
      }
      const answer = await ctx.agent.post<{ confirmed?: unknown }>(`/claims/${ctx.userId}/${req.kind}/${req.id}/verdict`, { verdict: 'confirmed' }, { timeoutMs: 15_000, retry: 'none' });
      if (answer?.confirmed !== true) throw new Error('you.verdict: the brain did not confirm');
      forgetPortrait(ctx.userId);
      forgetUnderstanding(ctx.userId);
      return { confirmed: true, rejected: false };
    },
    map: (r) => r,
  }));

  router.get('/you/portrait', door({
    name: 'you.portrait',
    bucket: 'read',
    request: Empty,
    call: async (ctx): Promise<{ portrait: Portrait; counts: PortraitCounts; cached: boolean }> => {
      const hit = cache.get(ctx.userId, ctx.now);
      if (hit) return { portrait: hit, counts: NO_COUNTS, cached: true };
      // Taken before the read: a forgetPortrait that lands during the brain's up-to-10 s answer makes the `set` below a no-op.
      const ticket = cache.ticket(ctx.userId);
      try {
        const answer = await ctx.agent.get<unknown>(`/portrait/${ctx.userId}`, AGENT);
        const brain = BrainPortrait.safeParse(answer);
        // Our bug or the brain's, never a half-mapped portrait: the kit answers `internal` and reports it. No content in the message.
        if (!brain.success) throw new Error('you.portrait: the brain answered an unexpected shape');
        const { portrait, counts } = mapPortrait(brain.data);
        cache.set(ctx.userId, portrait, ctx.now, ticket);
        return { portrait, counts, cached: false };
      } finally {
        cache.release(ctx.userId);
      }
    },
    map: (r) => ({ portrait: r.portrait }),
    // The kit's log line has a closed field list (utils/log.ts): `dropped` is the one count it can carry.
    logCounts: (r) => (r.counts.dropped > 0 ? { dropped: r.counts.dropped } : {}),
  }));

  // Y.live-steps (change 17, F110): what the search has found so far, from the brain's fast route (no LLM call; one
  // embedding and hybrid search, not counted against the spend cap), so the page can show real rows while the answer is written. A POST because the question travels
  // only in a body, never in a URL (contract 05 §6). Its rows carry no numbers: numbers belong to the answer.
  router.post('/you/search/sources', door({
    name: 'you.search.sources',
    bucket: 'write',
    request: SearchRequest,
    call: async (ctx, req): Promise<{ found: Found; dropped: number }> => {
      const answer = await ctx.agent.post<unknown>('/search/sources', { userId: ctx.userId, q: req.query }, FOUND_AGENT);
      const brain = BrainFound.safeParse(answer);
      // No content in the message, as on the search door.
      if (!brain.success) throw new Error('you.search.sources: the brain answered an unexpected shape');
      const ids = foundEntryIds(brain.data);
      const [contentTypes, storedTitles] = ids.length
        ? await Promise.all([store().contentTypes(ctx.userId, ids), store().storedTitles?.(ctx.userId, ids) ?? new Map<string, string>()])
        : [new Map<string, string | null>(), new Map<string, string>()];
      return mapFound(brain.data, { clientSearchId: req.clientSearchId.toLowerCase(), contentTypes, storedTitles });
    },
    map: (r) => ({ found: r.found }),
    // Counts only: never the query or a title.
    logCounts: (r) => (r.dropped > 0 ? { dropped: r.dropped } : {}),
  }));

  // The search is idempotent on its key (contract 05 §6): the key must equal the body's clientSearchId, as on /v2/diagnostics.
  router.post('/you/search', (req, res, next) => {
    // Compared without case: the phone sends the header lowercased and the body as Swift encodes a UUID, uppercase.
    const key = req.header('Idempotency-Key')?.toLowerCase();
    const searchId = (req.body as { clientSearchId?: unknown } | undefined)?.clientSearchId;
    if (key === undefined || typeof searchId !== 'string' || key !== searchId.toLowerCase()) {
      sendError(res, new DoorError('invalid_request'));
      return;
    }
    next();
  }, door({
    name: 'you.search',
    bucket: 'expensive',
    needsSubscription: true,
    request: SearchRequest,
    call: async (ctx, req): Promise<SearchResult> => {
      // One spelling for the replay key and search.id, as entries / conversation / shares do: a mixed-case retry replays, never pays twice.
      const clientSearchId = req.clientSearchId.toLowerCase();
      const replay = searchReplay.get(ctx.userId, clientSearchId, ctx.now);
      if (replay) {
        if (replay.query !== req.query) throw new DoorError('idempotency_mismatch');
        return { search: replay, counts: NO_SEARCH_COUNTS(replay), replayed: true };
      }
      const answer = await ctx.agent.post<unknown>('/search/answer', { userId: ctx.userId, q: req.query }, SEARCH_AGENT);
      const brain = BrainSearch.safeParse(answer);
      // Our bug or the brain's, never a half-mapped answer: the kit answers `internal` and reports it. No content in the message.
      if (!brain.success) throw new Error('you.search: the brain answered an unexpected shape');
      const ids = entryIds(brain.data);
      const [contentTypes, storedTitles] = ids.length
        ? await Promise.all([store().contentTypes(ctx.userId, ids), store().storedTitles?.(ctx.userId, ids) ?? new Map<string, string>()])
        : [new Map<string, string | null>(), new Map<string, string>()];
      const { search, counts } = mapSearch(brain.data, { clientSearchId, query: req.query, contentTypes, storedTitles });
      searchReplay.set(ctx.userId, clientSearchId, search, ctx.now);
      return { search, counts, replayed: false };
    },
    map: (r) => ({ search: r.search }),
    // Counts only (the kit's closed field list): never the query, a snippet, `why` or the brain's `cut` list.
    logCounts: (r) => (r.counts.dropped > 0 ? { dropped: r.counts.dropped } : {}),
  }));
}
