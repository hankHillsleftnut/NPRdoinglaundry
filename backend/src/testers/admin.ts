import { Router, type Request, type Response } from 'express';
import type { TesterReader } from './read.js';

/**
 * The tester dashboard's API, behind the admin secret (mounted by mountAdmin).
 *
 *   GET /admin/testers        every person: invite, app version, sources, items, goals, last event
 *   GET /admin/testers/:id    one person: profile, sources, intake, learned, goals, portrait, what Retro gave back, spend, usage
 *
 * Read only. Errors answer with a generic message; the reader logs table and code only.
 */
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function createAdminTesterRouter(reader: TesterReader): Router {
  const router = Router();
  const failed = (res: Response, err: unknown) => {
    console.error(`[admin] testers read failed (${err instanceof Error ? err.name : 'unknown'})`);
    res.status(500).json({ success: false, error: 'Failed to read testers' });
  };
  router.get('/', async (_req: Request, res: Response) => {
    try {
      // Every tester's email: never cached.
      res.set('Cache-Control', 'no-store');
      res.json({ success: true, data: await reader.list() });
    } catch (err) {
      failed(res, err);
    }
  });
  router.get('/:id', async (req: Request, res: Response) => {
    const id = String(req.params.id ?? '');
    if (!UUID.test(id)) { res.status(400).json({ success: false, error: 'id must be a UUID' }); return; }
    try {
      const page = await reader.person(id);
      if (!page) { res.status(404).json({ success: false, error: 'No such person' }); return; }
      // One person's goals and portrait: never cached, and opening it leaves a content-free trace (the user id only).
      res.set('Cache-Control', 'no-store');
      console.log(`[admin] testers person page opened user=${id}`);
      res.json({ success: true, data: page });
    } catch (err) {
      failed(res, err);
    }
  });
  return router;
}
