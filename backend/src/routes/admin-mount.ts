import path from 'path';
import express, { type Express } from 'express';
import { makeAdminAuth } from '../middleware/admin-auth.js';
import { adminRouter } from './admin.js';
import { createAdminDiagnosticsRouter } from './admin-diagnostics.js';
import type { DiagnosticsStore } from '../diagnostics/store.js';
import { createAdminFeedbackRouter } from '../feedback/admin.js';
import type { FeedbackStore } from '../feedback/store.js';
import { createAdminInviteRouter, type AdminInviteDeps } from '../invites/admin.js';
import { createAdminUsageRouter, type UsageReader } from '../usage/admin.js';

/**
 * Mounts `/admin`, `/dashboard` and the dashboard's files under `/public` only
 * when an admin secret is configured.
 * Admin exposes every user's content and can start paid runs, so with no
 * secret there is no admin at all, rather than a guessable default.
 * Returns whether it mounted.
 */
export function mountAdmin(app: Express, opts: {
  secret: string | null; publicDir: string; diagnostics?: DiagnosticsStore; invites?: AdminInviteDeps;
  usage?: { reader: UsageReader; now: () => number };
  feedback?: { store: FeedbackStore; now: () => number };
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
  app.get('/dashboard/feedback', (_req, res) => {
    res.sendFile(path.join(opts.publicDir, 'feedback.html'));
  });
  const auth = makeAdminAuth(opts.secret);
  if (opts.diagnostics) app.use('/admin/diagnostics', auth, createAdminDiagnosticsRouter(opts.diagnostics));
  if (opts.usage) app.use('/admin/usage', auth, createAdminUsageRouter(opts.usage));
  if (opts.feedback) app.use('/admin/feedback', auth, createAdminFeedbackRouter(opts.feedback));
  if (opts.invites) app.use('/admin', auth, createAdminInviteRouter(opts.invites));
  app.use('/admin', auth, adminRouter);
  return true;
}
