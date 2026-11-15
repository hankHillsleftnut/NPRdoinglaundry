import { Router, Request, Response } from 'express';
import { generateToken, getOrCreateUser } from '../middleware/auth.js';
import { devTestUserHandler } from '../services/dev-test-user.js';
import { config } from '../utils/config.js';

export interface AuthRouteDeps {
  getOrCreateUser: typeof getOrCreateUser;
  generateToken: typeof generateToken;
  isProduction: boolean;
}

/** What a retired old route answers (security sweep 15 Nov, V1): 410, in the old routes' body shape. */
export const RETIRED_BODY = { success: false, error: 'This version of Retrospect is no longer supported. Please update the app.' } as const;

export function retiredRoute(_req: Request, res: Response): void {
  res.status(410).json(RETIRED_BODY);
}

/** The old auth routes: the retired sign-in and refresh, and the development-only test user. */
export function createAuthRouter(deps: AuthRouteDeps): Router {
  const authRouter = Router();

  // POST /auth/signin and /auth/refresh - RETIRED (security sweep 15 Nov, V1). They issued the old 30-day
  // token, which skipped the invite gate and outlived sign-out. The live app signs in through /v2/auth, so
  // they answer 410 and issue nothing; app versions that still call them must update.
  authRouter.post(['/signin', '/refresh'], retiredRoute);

  // POST /auth/dev/test-user - DEV ONLY. See services/dev-test-user.ts: off in
  // production (404), and it only ever reaches `dev-test-user:` accounts.
  authRouter.post(
    '/dev/test-user',
    devTestUserHandler({ isProduction: deps.isProduction, getOrCreateUser: deps.getOrCreateUser, generateToken: deps.generateToken }),
  );

  return authRouter;
}

export const authRouter = createAuthRouter({
  getOrCreateUser,
  generateToken,
  // Fails closed (review L4): anything but an explicit development or test NODE_ENV counts as production.
  isProduction: !config.server.devOnlyAllowed,
});
