import type { Router } from 'express';
import { z } from 'zod';
import type { DoorFactory } from '../doors/door.js';
import type { DeviceStore } from './store.js';
import { APP_VERSION_PATTERN } from '../utils/log.js';

/**
 * Push tokens (BE.devices; contract 01 §7):
 *   POST   /v2/devices         { token, environment, appVersion? }   register, or move to this person
 *   DELETE /v2/devices/:token                                          sign-out; idempotent
 * Both answer `200 { success: true, data: {} }`. A token held by someone else
 * moves to the caller; an unknown or someone else's token on DELETE is still
 * 200, so the door never reveals whose token it is. The token is credential-like:
 * the log line is the door kit's fields only, and nothing here names it.
 */
export interface DeviceDoorDeps {
  store: DeviceStore;
}

/** Hex, 64-200 characters (an APNs token is 64 hex characters today). */
const Token = z.string().regex(/^[0-9a-fA-F]{64,200}$/);

export const RegisterBody = z.object({
  token: Token,
  environment: z.enum(['sandbox', 'production']),
  appVersion: z.string().max(20).regex(APP_VERSION_PATTERN).optional(),
}).strict();

const ByToken = z.object({ token: Token }).strict();

export function mountDeviceDoors(router: Router, door: DoorFactory, deps: DeviceDoorDeps): void {
  router.post('/devices', door({
    name: 'devices.register',
    bucket: 'write',
    request: RegisterBody,
    call: async (ctx, req) => {
      await deps.store.register(ctx.userId, { token: req.token, environment: req.environment, appVersion: req.appVersion ?? null });
      // The X-Time-Zone header, when it names a real zone: the sender never pushes at night in it (change 52).
      if (ctx.timeZone) await deps.store.rememberZone?.(ctx.userId, ctx.timeZone);
      return {};
    },
    map: () => ({}),
  }));

  router.delete('/devices/:token', door({
    name: 'devices.unregister',
    bucket: 'write',
    request: ByToken,
    call: async (ctx, req) => {
      await deps.store.unregister(ctx.userId, req.token);
      return {};
    },
    map: () => ({}),
  }));
}
