import path from 'path';
import express, { type Express } from 'express';
import { makeAdminAuth } from '../middleware/admin-auth.js';
import { adminRouter } from './admin.js';
import { createAdminDiagnosticsRouter } from './admin-diagnostics.js';
import type { DiagnosticsStore } from '../diagnostics/store.js';
import { createAdminInviteRouter, type AdminInviteDeps } from '../invites/admin.js';
import { createAdminTesterRouter } from '../testers/admin.js';
import type { TesterReader } from '../testers/read.js';

/**
 * Mounts `/admin`, `/dashboard` and the dashboard's files under `/public` only
 * when an admin secret is configured.
 * Admin exposes every user's content and can start paid runs, so with no
 * secret there is no admin at all, rather than a guessable default.
 * Returns whether it mounted.
 */
export function mountAdmin(app: Express, opts: {
  secret: string | null; publicDir: string; diagnostics?: DiagnosticsStore; invites?: AdminInviteDeps; testers?: TesterReader;
}): boolean {
  if (!opts.secret) {
    console.warn('[admin] ADMIN_SECRET is not set: /admin, /dashboard and /public are not mounted.');
    return false;
  }
  app.use('/public', express.static(opts.publicDir));
  app.get('/dashboard', (_req, res) => {
    res.sendFile(path.join(opts.publicDir, 'dashboard.html'));
  });
  app.get('/dashboard/diagnostics', (_req, res) => {
    res.sendFile(path.join(opts.publicDir, 'diagnostics.html'));
  });
  app.get('/dashboard/invites', (_req, res) => {
    res.sendFile(path.join(opts.publicDir, 'invites.html'));
  });
  // The tester dashboard: one page, people list and a page per person (#person/<id>).
  app.get('/dashboard/testers', (_req, res) => {
    res.sendFile(path.join(opts.publicDir, 'testers.html'));
  });
  const auth = makeAdminAuth(opts.secret);
  if (opts.diagnostics) app.use('/admin/diagnostics', auth, createAdminDiagnosticsRouter(opts.diagnostics));
  if (opts.testers) app.use('/admin/testers', auth, createAdminTesterRouter(opts.testers));
  if (opts.invites) app.use('/admin', auth, createAdminInviteRouter(opts.invites));
  app.use('/admin', auth, adminRouter);
  return true;
}
