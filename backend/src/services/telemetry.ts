import * as Sentry from '@sentry/node';

type Env = Record<string, string | undefined>;
type Reported = { request?: { url?: string; data?: unknown; headers?: Record<string, unknown>; cookies?: unknown; query_string?: unknown } };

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
 * The last line of defence: no event or trace carries a request body or authorization header. Sign-in
 * doors also lose cookies, query strings and fragments, including those embedded in the URL.
 * Route, status and counts stay useful.
 */
export function withoutSignInBody<E extends Reported>(event: E): E {
  const request = event.request;
  if (request) delete request.data;
  // RequestData attaches raw headers to events even with sendDefaultPii disabled.
  const headers = request?.headers;
  if (headers) {
    for (const name of Object.keys(headers)) {
      if (/^(proxy-)?authorization$/i.test(name)) delete headers[name];
    }
  }
  if (request && isSignInPath(request.url)) {
    delete request.cookies;
    delete request.query_string;
    request.url = request.url?.split(/[?#]/, 1)[0];
  }
  return event;
}

/**
 * Sentry's settings, in one place so a test can run Sentry exactly as the server does.
 *
 * Sentry's Node SDK attaches the incoming request body (up to 10 KB) to every event by default, and
 * `sendDefaultPii: false` does not turn that off. The HTTP integration never reads bodies, and both final
 * hooks strip any body another integration attached. Questions and titles need the same protection as credentials.
 */
export function sentryOptions(env: Env): Sentry.NodeOptions {
  return {
    dsn: env.SENTRY_DSN,
    environment: env.RETROSPECT_ENV ?? env.NODE_ENV ?? 'development',
    release: env.RENDER_GIT_COMMIT,
    tracesSampleRate: Number(env.SENTRY_TRACES_SAMPLE_RATE ?? 0.1),
    sendDefaultPii: false,
    integrations: [Sentry.httpIntegration({ ignoreIncomingRequestBody: () => true })],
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
