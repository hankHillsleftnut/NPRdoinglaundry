/**
 * The APNs client (change 52, F157): token auth (.p8, ES256) over HTTP/2, with
 * nothing but Node's own modules. One long-lived connection per Apple host,
 * reopened when Apple closes it or when it has sat idle for a minute; one provider token, renewed every 50 minutes
 * (Apple: no more often than every 20, never older than 60).
 *
 * Off unless configured: `apnsSettingsFrom` answers null until APNS_KEY,
 * APNS_KEY_ID, APNS_TEAM_ID and APNS_TOPIC are all set (and PUSH_SEND_ENABLED
 * is not "false"), and then nothing here is built and nothing connects.
 *
 * Two push types: `alert` (the banner, change 52) and `liveactivity` (ActivityKit
 * push-to-start, update and end; F164). Same connection, same token, another
 * topic. Which Live Activities exist and what they show is not decided here.
 *
 * Nothing here logs. A device token is credential-like and the payload is the
 * person's: neither appears in a result, an error or a log line.
 */
import { createPrivateKey, sign, type KeyObject } from 'node:crypto';
import { connect, constants, type ClientHttp2Session, type ClientHttp2Stream } from 'node:http2';

export interface ApnsSettings { key: string; keyId: string; teamId: string; topic: string }
export type ApnsEnvironment = 'sandbox' | 'production';
export interface ApnsDevice { token: string; environment: ApnsEnvironment }
/** `alert`: a banner to a device token. `liveactivity`: ActivityKit push-to-start, update or end, to that activity's own token. */
export type ApnsPushType = 'alert' | 'liveactivity';
export interface ApnsNote {
  /** Default `alert`. A Live Activity push goes to the topic `<bundle id>.push-type.liveactivity`. */
  pushType?: ApnsPushType;
  /** Default 10 (now). 5 for a Live Activity update that can wait (Apple budgets priority-10 updates). */
  priority?: 5 | 10;
  payload: Record<string, unknown>;
  /** When Apple should stop trying (ms since 1970). */
  expiresAt: number;
  /** A retried send replaces itself instead of stacking; at most 64 bytes. */
  collapseId?: string;
}
/**
 * sent: Apple took it. remove: this token will never work again, delete it.
 * retry: NOT delivered, try again later (Apple said so, the connection was
 * never made, or HTTP/2 says the request was not processed: a refused stream,
 * a GOAWAY before it). unknown: the request went out on a live connection and no
 * answer came back; it may have arrived, so it must never be sent again.
 * auth: our provider token was refused. config: our request is wrong (topic,
 * payload); deleting tokens would not help.
 */
export type ApnsOutcome = 'sent' | 'remove' | 'retry' | 'unknown' | 'auth' | 'config';
export interface ApnsResult { outcome: ApnsOutcome; status: number; reason: string | null }
export interface ApnsClient { send(device: ApnsDevice, note: ApnsNote): Promise<ApnsResult>; close(): void }

export const APNS_HOSTS: Record<ApnsEnvironment, string> = {
  sandbox: 'https://api.sandbox.push.apple.com',
  production: 'https://api.push.apple.com',
};
export const TOKEN_LIFETIME_MS = 50 * 60 * 1000;
export const MIN_TOKEN_AGE_MS = 20 * 60 * 1000;
export const MAX_PAYLOAD_BYTES = 4096;
const REQUEST_TIMEOUT_MS = 10_000;
/** A connection unused for this long is closed and a new one made for the next send. */
export const IDLE_CLOSE_MS = 60_000;

/** The .p8 as PEM text, or null. Only what Apple accepts: an EC key on P-256 (ES256). */
function readKey(raw: string): string | null {
  let text = raw.trim();
  if (!text) return null;
  if (!text.includes('BEGIN')) {
    try { text = Buffer.from(text, 'base64').toString('utf8').trim(); } catch { return null; }
  }
  text = text.replace(/\\n/g, '\n');
  try {
    const key = createPrivateKey(text);
    return key.asymmetricKeyType === 'ec' && key.asymmetricKeyDetails?.namedCurve === 'prime256v1' ? text : null;
  } catch {
    return null;
  }
}

/** The switch someone reaches for in a hurry: on only when unset or plainly "on". Anything else is off. */
export function pushSendEnabled(value: string | undefined): boolean {
  return value === undefined || ['true', '1', 'on', 'yes'].includes(value.trim().toLowerCase());
}

/** The settings from the environment, or null: then the sender never starts. */
export function apnsSettingsFrom(env: Record<string, string | undefined>): ApnsSettings | null {
  if (!pushSendEnabled(env.PUSH_SEND_ENABLED)) return null;
  const key = readKey(env.APNS_KEY ?? '');
  const keyId = (env.APNS_KEY_ID ?? '').trim();
  const teamId = (env.APNS_TEAM_ID ?? '').trim();
  const topic = (env.APNS_TOPIC ?? '').trim();
  return key && keyId && teamId && topic ? { key, keyId, teamId, topic } : null;
}

const b64 = (v: unknown) => Buffer.from(JSON.stringify(v)).toString('base64url');

/** The provider token: an ES256 JWT with `kid`, `iss` (team) and `iat` (seconds). */
export function providerToken(settings: ApnsSettings, iatSeconds: number, key: KeyObject = createPrivateKey(settings.key)): string {
  const head = `${b64({ alg: 'ES256', kid: settings.keyId })}.${b64({ iss: settings.teamId, iat: iatSeconds })}`;
  return `${head}.${sign('sha256', Buffer.from(head), { key, dsaEncoding: 'ieee-p1363' }).toString('base64url')}`;
}

/** The topic Apple expects for each push type. */
export function topicFor(bundleId: string, pushType: ApnsPushType): string {
  return pushType === 'liveactivity' ? `${bundleId}.push-type.liveactivity` : bundleId;
}

export type LiveActivityEvent =
  /** Push-to-start (iOS 17.2+): sent to the app's push-to-start token; needs the attributes and an alert. */
  | { event: 'start'; attributesType: string; attributes: Record<string, unknown>; contentState: Record<string, unknown>; alert: { title: string; body: string }; staleAt?: number }
  | { event: 'update'; contentState: Record<string, unknown>; alert?: { title: string; body: string }; staleAt?: number }
  | { event: 'end'; contentState?: Record<string, unknown>; dismissAt?: number };

/** The `aps` body ActivityKit reads. Times are ms in, seconds out. The family's content is the caller's (F164). */
export function liveActivityPayload(e: LiveActivityEvent, nowMs: number): Record<string, unknown> {
  const seconds = (ms: number) => Math.floor(ms / 1000);
  const aps: Record<string, unknown> = { timestamp: seconds(nowMs), event: e.event };
  if (e.event === 'start') {
    aps['attributes-type'] = e.attributesType;
    aps.attributes = e.attributes;
  }
  if (e.event !== 'end' || e.contentState) aps['content-state'] = e.contentState ?? {};
  if (e.event !== 'end' && e.alert) aps.alert = e.alert;
  if (e.event !== 'end' && e.staleAt !== undefined) aps['stale-date'] = seconds(e.staleAt);
  if (e.event === 'end' && e.dismissAt !== undefined) aps['dismissal-date'] = seconds(e.dismissAt);
  return { aps };
}

const REMOVE = new Set(['Unregistered', 'ExpiredToken', 'BadDeviceToken']);

/** What Apple's answer means. Only three reasons ever delete a token; a wrong topic or key never does. */
export function classify(status: number, reason: string | null): ApnsOutcome {
  if (status === 200) return 'sent';
  if (reason && REMOVE.has(reason) && (status === 410 || status === 400)) return 'remove';
  if (status === 410) return 'remove';
  if (status === 403) return 'auth';
  if (status === 400 || status === 404 || status === 405 || status === 413) return 'config';
  return 'retry';
}

/**
 * Pure: a GOAWAY names the last stream the server may have acted on. A request on a later stream was
 * certainly not processed (RFC 9113 section 6.8) and may be sent again; one at or before it may have been.
 */
export function notProcessedByGoaway(streamId: number | undefined, lastStreamId: number): boolean {
  return streamId !== undefined && streamId > lastStreamId;
}

export interface ApnsDeps {
  now: () => number;
  /** Test seam: where each environment's requests go. */
  hosts: Record<ApnsEnvironment, string>;
  /** How long to wait for Apple's answer. */
  timeoutMs: number;
  /** Test seam: how a connection is opened (a test can make it slow to come up). */
  connect: (origin: string) => ClientHttp2Session;
}

export function createApnsClient(settings: ApnsSettings, deps: Partial<ApnsDeps> = {}): ApnsClient {
  const now = deps.now ?? Date.now;
  const hosts = deps.hosts ?? APNS_HOSTS;
  const timeoutMs = deps.timeoutMs ?? REQUEST_TIMEOUT_MS;
  const open = deps.connect ?? ((origin: string) => connect(origin));
  const key = createPrivateKey(settings.key);
  const sessions = new Map<string, { s: ClientHttp2Session; lastUsed: number }>();
  /** Connections that have come up (their `connect` event fired): only on these can a request have left. */
  const up = new WeakSet<ClientHttp2Session>();
  let token: { value: string; at: number } | null = null;

  const bearer = (): string => {
    const t = now();
    if (!token || t - token.at >= TOKEN_LIFETIME_MS || t < token.at) token = { value: providerToken(settings, Math.floor(t / 1000), key), at: t };
    return token.value;
  };

  /**
   * One connection per host, but never one that has sat idle: a path that died quietly in between
   * (a NAT timeout, a middlebox) would swallow the next request, and silence after a request has
   * left can only be called "unknown". A send after a pause starts with a fresh connect instead,
   * where failure is a clean "not delivered" (review 2, N2).
   */
  const session = (origin: string): ClientHttp2Session => {
    const kept = sessions.get(origin);
    if (kept && !kept.s.closed && !kept.s.destroyed) {
      if (now() - kept.lastUsed <= IDLE_CLOSE_MS && now() >= kept.lastUsed) {
        kept.lastUsed = now();
        return kept.s;
      }
      sessions.delete(origin);
      kept.s.close();
    }
    const s = open(origin);
    const drop = () => { if (sessions.get(origin)?.s === s) sessions.delete(origin); };
    s.on('error', drop);
    s.on('close', drop);
    // Apple retires connections with GOAWAY as a matter of routine: no new request rides this one.
    s.on('goaway', () => { drop(); s.close(); });
    s.once('connect', () => up.add(s));
    s.unref();
    sessions.set(origin, { s, lastUsed: now() });
    return s;
  };

  return {
    send(device, note) {
      const body = Buffer.from(JSON.stringify(note.payload));
      if (body.length > MAX_PAYLOAD_BYTES) return Promise.resolve({ outcome: 'config', status: 0, reason: 'PayloadTooLarge' });
      if (note.collapseId !== undefined && Buffer.byteLength(note.collapseId) > 64) return Promise.resolve({ outcome: 'config', status: 0, reason: 'BadCollapseId' });
      if (!/^[0-9a-fA-F]{64,200}$/.test(device.token)) return Promise.resolve({ outcome: 'remove', status: 0, reason: 'BadDeviceToken' });
      return new Promise<ApnsResult>((resolve) => {
        let settled = false;
        let s: ClientHttp2Session | undefined;
        let status = 0;
        const chunks: Buffer[] = [];
        // A request that left on a live connection may have reached Apple even when no answer comes back.
        let mayHaveArrived = false;
        const onItsWay = () => { if (!settled) mayHaveArrived = true; };
        const answer = (): ApnsResult => {
          let reason: string | null = null;
          try {
            const parsed = JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}') as { reason?: unknown };
            reason = typeof parsed.reason === 'string' && /^[A-Za-z]{1,60}$/.test(parsed.reason) ? parsed.reason : null;
          } catch { /* a body that is not JSON carries no reason */ }
          const outcome = classify(status, reason);
          // A refused provider token is replaced, but never sooner than Apple allows a new one (20 minutes):
          // signing again at once would only add TooManyProviderTokenUpdates to a wrong key id or team id.
          if (outcome === 'auth' && token && now() - token.at >= MIN_TOKEN_AGE_MS) token = null;
          return { outcome, status, reason };
        };
        // Apple's status is its answer, even when the rest of the reply never comes.
        const lost = () => done(status ? answer() : mayHaveArrived ? { outcome: 'unknown', status: 0, reason: 'no answer' } : { outcome: 'retry', status: 0, reason: 'connection' });
        // HTTP/2 guarantees these were not processed: a refused stream, or a GOAWAY that names an earlier stream as its last.
        const notProcessed = () => done(status ? answer() : { outcome: 'retry', status: 0, reason: 'refused' });
        const onGoaway = (_code: number, lastStreamID: number) => { if (notProcessedByGoaway(req?.id, lastStreamID)) notProcessed(); };
        let req: ClientHttp2Stream | undefined;
        const done = (r: ApnsResult) => {
          if (settled) return;
          settled = true;
          s?.removeListener('error', lost);
          s?.removeListener('connect', onItsWay);
          s?.removeListener('goaway', onGoaway);
          resolve(r);
        };
        const origin = hosts[device.environment];
        try {
          s = session(origin);
        } catch {
          return lost();
        }
        s.once('error', lost);
        s.on('goaway', onGoaway);
        req = s.request({
          [constants.HTTP2_HEADER_METHOD]: 'POST',
          [constants.HTTP2_HEADER_PATH]: `/3/device/${device.token}`,
          authorization: `bearer ${bearer()}`,
          'apns-topic': topicFor(settings.topic, note.pushType ?? 'alert'),
          'apns-push-type': note.pushType ?? 'alert',
          'apns-priority': String(note.priority ?? 10),
          'apns-expiration': String(Math.floor(note.expiresAt / 1000)),
          ...(note.collapseId ? { 'apns-collapse-id': note.collapseId } : {}),
          'content-type': 'application/json',
          'content-length': String(body.length),
        });
        const stream = req;
        const refused = () => stream.rstCode === constants.NGHTTP2_REFUSED_STREAM;
        stream.setTimeout(timeoutMs, () => {
          const left = mayHaveArrived;
          lost();
          if (!left && s) {
            // The connection never came up, so the answer is "not delivered". But the request is still queued on it,
            // and closing a stream that has no id yet does not take it out of the queue: when the connection did come
            // up, Node would write the whole request and the retry would make two (review 3, T1). The connection goes.
            if (sessions.get(origin)?.s === s) sessions.delete(origin);
            s.destroy();
          } else {
            stream.close(constants.NGHTTP2_CANCEL);
          }
        });
        stream.on('response', (h) => { status = Number(h[constants.HTTP2_HEADER_STATUS]) || 0; });
        stream.on('data', (c: Buffer) => chunks.push(c));
        // An error is always followed by close, and only then is the reset code known: decide there.
        stream.on('error', (err: Error) => { if (/REFUSED_STREAM/.test(err.message)) notProcessed(); });
        stream.on('close', () => (refused() ? notProcessed() : lost()));
        stream.on('end', () => (status ? done(answer()) : lost()));
        stream.end(body);
        // From here on, once the connection is up, the request is on its way: silence is no longer "not delivered".
        if (up.has(s)) onItsWay(); else s.once('connect', onItsWay);
      });
    },
    close() {
      for (const { s } of sessions.values()) s.close();
      sessions.clear();
    },
  };
}
