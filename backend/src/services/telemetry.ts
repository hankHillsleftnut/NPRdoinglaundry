import * as Sentry from '@sentry/node';

type Env = Record<string, string | undefined>;
type Reported = { request?: { url?: string; data?: unknown; cookies?: unknown; query_string?: unknown } };

/**
 * The sign-in doors: `/v2/auth/*` (Apple, Google, refresh, signout, and the test sign-in) and the old
 * `/auth/*`. Their request bodies are credentials: an identity token with its nonce, a refresh token, or the
 * test sign-in's shared secret. None of that may ever leave in a bug report (f064).
 */
export function isSignInPath(url: string | undefined): boolean {
  if (!url) return false;
  let path = url;
  try {
    path = new URL(url, 'http://local').pathname;
  } catch {
    // Not a URL we can read: judge the text as it is.
  }
  return /^\/(v2\/)?auth(\/|$)/i.test(path);
}

/**
 * The last line of defence: whatever an integration attached, an event or trace from a sign-in door goes out
 * with no body, no cookies and no query string. Everything else is left as it was.
 */
export function withoutSignInBody<E extends Reported>(event: E): E {
  const request = event.request;
  if (request && isSignInPath(request.url)) {
    delete request.data;
    delete request.cookies;
    delete request.query_string;
  }
  return event;
}

/**
 * Sentry's settings, in one place so a test can run Sentry exactly as the server does.
 *
 * Sentry's Node SDK attaches the incoming request body (up to 10 KB) to every event by default, and
 * `sendDefaultPii: false` does not turn that off. Two locks keep a sign-in body out (f064): the HTTP
 * integration is told not to read those bodies at all, and `beforeSend` strips one if anything attached it anyway.
 */
export function sentryOptions(env: Env): Sentry.NodeOptions {
  return {
    dsn: env.SENTRY_DSN,
    environment: env.RETROSPECT_ENV ?? env.NODE_ENV ?? 'development',
    release: env.RENDER_GIT_COMMIT,
    tracesSampleRate: Number(env.SENTRY_TRACES_SAMPLE_RATE ?? 0.1),
    sendDefaultPii: false,
    integrations: [Sentry.httpIntegration({ ignoreIncomingRequestBody: (url) => isSignInPath(url) })],
    beforeSend: (event) => withoutSignInBody(event),
    beforeSendTransaction: (event) => withoutSignInBody(event),
  };
}

if (process.env.SENTRY_DSN) {
  Sentry.init(sentryOptions(process.env));
}

export function captureException(error: unknown, context?: Record<string, unknown>): void {
  Sentry.captureException(error, { extra: context });
}
