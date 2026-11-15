import * as Sentry from '@sentry/node';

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

/** Scrubs every string value of a span's or event's data in place (url, http.target, url.full, url.path, …). */
function scrubData(data: Record<string, unknown> | undefined): void {
  if (!data) return;
  for (const [key, value] of Object.entries(data)) data[key] = scrubInviteCodes(value);
}

/** Scrubs strings at any depth (arrays and plain objects, in place), for `extra`, whose shape callers choose (f244). */
function scrubDeep(value: unknown, depth = 0): unknown {
  if (typeof value === 'string') return scrubInviteCodes(value);
  if (depth > 6 || value === null || typeof value !== 'object') return value;
  if (Array.isArray(value)) {
    for (let i = 0; i < value.length; i++) value[i] = scrubDeep(value[i], depth + 1);
    return value;
  }
  const record = value as Record<string, unknown>;
  for (const [key, item] of Object.entries(record)) record[key] = scrubDeep(item, depth + 1);
  return value;
}

type Span = { description?: string; data?: Record<string, unknown> };
type Event = {
  transaction?: string;
  request?: { url?: string; query_string?: unknown; headers?: Record<string, unknown> };
  extra?: Record<string, unknown>;
  tags?: Record<string, unknown>;
  spans?: Span[];
  contexts?: { trace?: { description?: string; data?: Record<string, unknown> } };
  breadcrumbs?: { message?: string; data?: Record<string, unknown> }[];
};

export function scrubSpan<T extends Span>(span: T): T {
  if (span.description !== undefined) span.description = scrubInviteCodes(span.description);
  scrubData(span.data);
  return span;
}

export function scrubEvent<T extends Event>(event: T): T {
  if (event.transaction !== undefined) event.transaction = scrubInviteCodes(event.transaction);
  if (event.request?.url !== undefined) {
    const before = event.request.url;
    event.request.url = scrubInviteCodes(before);
    if (event.request.url !== before) delete event.request.query_string;
  }
  scrubData(event.request?.headers);
  if (event.extra) scrubDeep(event.extra);
  scrubData(event.tags);
  for (const span of event.spans ?? []) scrubSpan(span);
  if (event.contexts?.trace) scrubSpan(event.contexts.trace);
  for (const crumb of event.breadcrumbs ?? []) {
    if (crumb.message !== undefined) crumb.message = scrubInviteCodes(crumb.message);
    scrubData(crumb.data);
  }
  return event;
}

if (process.env.SENTRY_DSN) {
  Sentry.init({
    dsn: process.env.SENTRY_DSN,
    environment: process.env.RETROSPECT_ENV ?? process.env.NODE_ENV ?? 'development',
    release: process.env.RENDER_GIT_COMMIT,
    tracesSampleRate: Number(process.env.SENTRY_TRACES_SAMPLE_RATE ?? 0.1),
    sendDefaultPii: false,
    beforeSend: (event) => scrubEvent(event),
    beforeSendTransaction: (event) => scrubEvent(event),
    beforeSendSpan: (span) => scrubSpan(span),
  });
}

export function captureException(error: unknown, context?: Record<string, unknown>): void {
  Sentry.captureException(error, { extra: context });
}
