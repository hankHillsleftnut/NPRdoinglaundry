import { Router, type Request, type Response } from 'express';

/**
 * "Where people stop" (migration 051), behind the admin secret:
 *   GET /admin/usage/funnel?days=30   { days, steps: [{step, people}], stops: [{screen, people}] }
 * Counts only: no ids, no names. `notReady: true` when 048 or 051 is not applied yet.
 */
export interface UsageReader {
  funnel(sinceIso: string): Promise<Array<{ step: string; people: number }>>;
  stops(sinceIso: string, nowIso: string): Promise<Array<{ screen: string; people: number }>>;
}

interface RpcClient {
  rpc(fn: string, args: Record<string, unknown>): PromiseLike<{ data: unknown; error: { code?: string } | null }>;
}

/** The table (42P01) or the function (42883, PGRST202) is not there yet. */
export class UsageNotReady extends Error {}
const MISSING = new Set(['42P01', '42883', 'PGRST202', 'PGRST205']);

export function supabaseUsageReader(db: RpcClient): UsageReader {
  const read = async <T>(fn: string, args: Record<string, unknown>): Promise<T[]> => {
    const { data, error } = await db.rpc(fn, args);
    if (error && MISSING.has(error.code ?? '')) throw new UsageNotReady(fn);
    if (error) throw new Error(`${fn} failed (${error.code ?? 'unknown'})`);
    return Array.isArray(data) ? data as T[] : [];
  };
  return {
    funnel: (since) => read('usage_funnel', { p_since: since }),
    stops: (since, now) => read('usage_stops', { p_since: since, p_now: now }),
  };
}

export function createAdminUsageRouter(deps: { reader: UsageReader; now: () => number }): Router {
  const router = Router();
  router.get('/funnel', async (req: Request, res: Response) => {
    const days = req.query.days === undefined ? 30 : Number(req.query.days);
    if (!Number.isInteger(days) || days < 1 || days > 90) {
      res.status(400).json({ success: false, error: 'days is 1 to 90' });
      return;
    }
    const now = deps.now();
    const since = new Date(now - days * 24 * 60 * 60 * 1000).toISOString();
    res.set('Cache-Control', 'no-store');
    try {
      const [steps, stops] = await Promise.all([deps.reader.funnel(since), deps.reader.stops(since, new Date(now).toISOString())]);
      res.json({ success: true, data: { days, notReady: false, steps, stops } });
    } catch (err) {
      if (err instanceof UsageNotReady) {
        res.json({ success: true, data: { days, notReady: true, steps: [], stops: [] } });
        return;
      }
      console.error(`[admin] usage read failed (${err instanceof Error ? err.name : 'unknown'})`);
      res.status(500).json({ success: false, error: 'Failed to read usage' });
    }
  });
  return router;
}
