import * as Sentry from '@sentry/node';

type Env = Record<string, string | undefined>;

/*
 * What a bug report (a Sentry event, transaction or span) may carry. Security sweep 15 Nov, P1: Sentry's Node
 * SDK attaches the incoming request body (up to 10 KB) to every event by default, and `sendDefaultPii: false`
 * does not turn that off, so a 5xx on /v2/entries sent the entry's text, and one on the invite doors sent the
 * code. Nothing personal is block-listed here: everything is dropped except the fields named below.
 *
 * Three locks, each enough on its own:
 *   1. the HTTP integration never reads an incoming body (`maxIncomingRequestBodySize: 'none'`);
 *   2. the request-data integration never copies a body, cookies, query string or IP onto an event;
 *   3. beforeSend / beforeSendTransaction / beforeSendSpan rebuild every request, span and breadcrumb from an
 *      allow-list, whatever an integration attached.
 * f064 (sign-in bodies) and f244 (invite codes in paths) are kept, and now hold on every route.
 */

/** The request fields an event keeps. Everything else (data, cookies, query_string, env, …) is dropped. */
const KEPT_REQUEST_FIELDS = ['method', 'url'] as const;

/** The request headers an event keeps, lower case. Authorization, Cookie, Referer and everything else are dropped. */
const KEPT_HEADERS = new Set(['content-type', 'content-length', 'user-agent', 'x-app-version']);

/**
 * The span and breadcrumb attributes kept. URLs and targets keep their path only (the query goes, see
 * `withoutQuery`); a query attribute (`http.query`, `url.query`), a database statement, a peer IP or a
 * request-header attribute is not on the list, so it never leaves.
 */
const KEPT_SPAN_KEYS = new Set([
  'http.method', 'http.request.method', 'http.request.method_original', 'http.status_code', 'http.response.status_code',
  'http.route', 'http.url', 'http.target', 'http.host', 'http.scheme', 'http.flavor',
  'http.request_content_length', 'http.request_content_length_uncompressed',
  'http.response_content_length', 'http.response_content_length_uncompressed',
  'url', 'url.full', 'url.path', 'url.scheme', 'server.address', 'server.port',
  'net.host.name', 'net.host.port', 'net.transport', 'network.protocol.name', 'network.protocol.version',
  'express.name', 'express.type', 'db.system', 'db.name', 'db.operation', 'db.operation.name', 'db.collection.name',
  'method', 'status_code', 'reason', 'type', 'category', 'level',
]);
const KEPT_SPAN_PREFIXES = ['sentry.', 'otel.'];

/**
 * The breadcrumb categories kept: outgoing requests only, whose URL loses its query and whose data is
 * allow-listed. Everything else is dropped whole, `console` above all: a log line is free text and can carry a
 * person's words (security sweep review f286). The console integration is also left out, so none is made.
 */
const KEPT_BREADCRUMB_CATEGORIES = new Set(['http', 'fetch', 'xhr', 'navigation']);

function keptSpanKey(key: string): boolean {
  return KEPT_SPAN_KEYS.has(key) || KEPT_SPAN_PREFIXES.some((prefix) => key.startsWith(prefix));
}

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
 * An invite link's code is the secret itself (invites/codes.ts), and it travels in the path: `/i/<code>` and
 * `/public/invites/<code>`. Sentry's HTTP tracing records the full URL on spans, so every URL Sentry is sent
 * goes through here first and the code becomes the route's `:code` (third review, L5). The query is dropped
 * on those two routes too. Express routes are case-insensitive, so `/I/<code>` reaches the same door and the
 * match ignores case (f244).
 */
const INVITE_PATH = /(\/i|\/public\/invites)\/[^/?#\s"']+(?:\?[^#\s"']*)?/gi;

export function scrubInviteCodes(text: string): string;
export function scrubInviteCodes(text: unknown): unknown;
export function scrubInviteCodes(text: unknown): unknown {
  return typeof text === 'string' ? text.replace(INVITE_PATH, '$1/:code') : text;
}

/** A URL, path or span name with its query string and fragment cut off, and any invite code scrubbed. */
export function withoutQuery(text: string): string;
export function withoutQuery(text: unknown): unknown;
export function withoutQuery(text: unknown): unknown {
  if (typeof text !== 'string') return text;
  return scrubInviteCodes(text).replace(/[?#][^\s"']*/g, '');
}

type Fields = Record<string, unknown>;

/** The request rebuilt from the allow-list: method, the URL without its query, and the kept headers. */
export function keptRequest<R extends object>(request: R): R {
  const source = request as Fields;
  const kept: Fields = {};
  for (const field of KEPT_REQUEST_FIELDS) {
    if (source[field] !== undefined) kept[field] = field === 'url' ? withoutQuery(source[field]) : source[field];
  }
  if (source.headers && typeof source.headers === 'object') {
    const headers: Fields = {};
    for (const [name, value] of Object.entries(source.headers as Fields)) {
      if (KEPT_HEADERS.has(name.toLowerCase())) headers[name] = value;
    }
    if (Object.keys(headers).length > 0) kept.headers = headers;
  }
  return kept as R;
}

/** Span or breadcrumb attributes rebuilt from the allow-list, URL-ish values without their query. */
function keptData(data: Fields): Fields {
  const kept: Fields = {};
  for (const [key, value] of Object.entries(data)) {
    if (keptSpanKey(key)) kept[key] = withoutQuery(value);
  }
  return kept;
}

/** Scrubs strings at any depth (arrays and plain objects, in place), for `extra`, whose shape callers choose (f244). */
function scrubDeep(value: unknown, depth = 0): unknown {
  if (typeof value === 'string') return scrubInviteCodes(value);
  if (depth > 6 || value === null || typeof value !== 'object') return value;
  if (Array.isArray(value)) {
    for (let i = 0; i < value.length; i++) value[i] = scrubDeep(value[i], depth + 1);
    return value;
  }
  const record = value as Fields;
  for (const [key, item] of Object.entries(record)) record[key] = scrubDeep(item, depth + 1);
  return value;
}

type Span = { description?: string; op?: string; data?: object };
type Crumb = { category?: string; message?: string; data?: object };

/** A breadcrumb from a kept category, its message without a query and its data allow-listed; any other is dropped (null). */
export function keptBreadcrumb<C extends Crumb>(crumb: C): C | null {
  if (!crumb.category || !KEPT_BREADCRUMB_CATEGORIES.has(crumb.category)) return null;
  if (crumb.message !== undefined) crumb.message = withoutQuery(crumb.message);
  if (crumb.data) crumb.data = keptData(crumb.data as Fields);
  return crumb;
}
type Event = {
  transaction?: string;
  request?: object;
  extra?: object;
  tags?: object;
  spans?: Span[];
  contexts?: { trace?: Span };
  breadcrumbs?: Crumb[];
};

/**
 * A span keeps its allow-listed attributes, and its name loses any query. A database span's name is its
 * statement, so it becomes the operation only (`db select`): query text never leaves.
 */
export function scrubSpan<T extends Span>(span: T): T {
  const data = span.data as Fields | undefined;
  if (span.op?.startsWith('db') || data?.['db.system'] !== undefined) {
    const operation = data?.['db.operation'] ?? data?.['db.operation.name'];
    span.description = typeof operation === 'string' ? `db ${operation}` : 'db';
  } else if (span.description !== undefined) {
    span.description = withoutQuery(span.description);
  }
  if (data) (span as Span).data = keptData(data);
  return span;
}

/** Every event and transaction goes through here: request, spans, trace, breadcrumbs, extra and tags. */
export function scrubEvent<T extends Event>(event: T): T {
  if (event.transaction !== undefined) event.transaction = withoutQuery(event.transaction);
  if (event.request) event.request = keptRequest(event.request);
  if (event.extra) scrubDeep(event.extra);
  if (event.tags) scrubDeep(event.tags);
  for (const span of event.spans ?? []) scrubSpan(span);
  if (event.contexts?.trace) scrubSpan(event.contexts.trace);
  if (event.breadcrumbs) event.breadcrumbs = event.breadcrumbs.map(keptBreadcrumb).filter((c): c is Crumb => c !== null);
  return event;
}

/**
 * f064's lock, kept under its own name: an event or trace from a sign-in door goes out with no body, no
 * cookies and no query string. scrubEvent now does this (and more) on every route; this stays as the
 * explicit sign-in check that f064's tests name.
 */
export function withoutSignInBody<E extends { request?: object }>(event: E): E {
  const request = event.request as Fields | undefined;
  if (request && isSignInPath(typeof request.url === 'string' ? request.url : undefined)) {
    delete request.data;
    delete request.cookies;
    delete request.query_string;
  }
  return event;
}

/** Sentry's settings, in one place so a test can run Sentry exactly as the server does. */
export function sentryOptions(env: Env): Sentry.NodeOptions {
  return {
    dsn: env.SENTRY_DSN,
    environment: env.RETROSPECT_ENV ?? env.NODE_ENV ?? 'development',
    release: env.RENDER_GIT_COMMIT,
    tracesSampleRate: Number(env.SENTRY_TRACES_SAMPLE_RATE ?? 0.1),
    sendDefaultPii: false,
    // The defaults, minus Console (log lines are free text, f286), with Http and RequestData set as above.
    integrations: (defaults) => [
      ...defaults.filter((i) => !['Console', 'Http', 'RequestData'].includes(i.name)),
      Sentry.httpIntegration({ ignoreIncomingRequestBody: () => true, maxIncomingRequestBodySize: 'none' }),
      Sentry.requestDataIntegration({ include: { cookies: false, data: false, ip: false, query_string: false, headers: true, url: true } }),
    ],
    beforeBreadcrumb: (crumb) => keptBreadcrumb(crumb),
    beforeSend: (event) => scrubEvent(withoutSignInBody(event)),
    beforeSendTransaction: (event) => scrubEvent(withoutSignInBody(event)),
    beforeSendSpan: (span) => scrubSpan(span),
  };
}

if (process.env.SENTRY_DSN) {
  Sentry.init(sentryOptions(process.env));
}

export function captureException(error: unknown, context?: Record<string, unknown>): void {
  Sentry.captureException(error, { extra: context });
}
