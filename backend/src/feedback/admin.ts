import { Router, type Request, type Response } from 'express';
import type { FeedbackStore } from './store.js';

/**
 * What people wrote to us, behind the admin secret:
 *   GET  /admin/feedback?open=1&limit=100       newest first; open=1 leaves out what is handled
 *   POST /admin/feedback/:id/handled {handled}  mark it, or put it back
 */
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function createAdminFeedbackRouter(deps: { store: FeedbackStore; now: () => number }): Router {
  const router = Router();
  const failed = (res: Response, err: unknown) => {
    console.error(`[admin] feedback failed (${err instanceof Error ? err.name : 'unknown'})`);
    res.status(500).json({ success: false, error: 'Feedback action failed' });
  };
  router.get('/', async (req: Request, res: Response) => {
    const limit = req.query.limit === undefined ? 100 : Number(req.query.limit);
    if (!Number.isInteger(limit) || limit < 1 || limit > 500) {
      res.status(400).json({ success: false, error: 'limit is 1 to 500' });
      return;
    }
    res.set('Cache-Control', 'no-store');
    try {
      res.json({ success: true, data: await deps.store.list({ open: req.query.open === '1', limit }) });
    } catch (err) {
      failed(res, err);
    }
  });
  router.post('/:id/handled', async (req: Request, res: Response) => {
    const id = String(req.params.id ?? '');
    const handled = (req.body as { handled?: unknown } | undefined)?.handled;
    if (!UUID.test(id) || typeof handled !== 'boolean') {
      res.status(400).json({ success: false, error: 'an id, and handled true or false' });
      return;
    }
    try {
      const found = await deps.store.handled(id, handled ? new Date(deps.now()).toISOString() : null);
      if (!found) res.status(404).json({ success: false, error: 'No such message' });
      else res.json({ success: true, data: {} });
    } catch (err) {
      failed(res, err);
    }
  });
  return router;
}
