/**
 * The sender's rows (migration 046's functions): one call each. Errors carry
 * the database code only: a message could carry a token or the person's words.
 */
import type { AccessRpcClient } from '../access/store.js';
import type { ApnsDevice } from './apns.js';
import type { PushKind } from './schedule.js';

export type DropReason = 'off' | 'no_zone' | 'stale' | 'one_a_day' | 'no_device';
export type RetryReason = 'apns_config' | 'apns_auth' | 'apns_retry';

/** Something that became ready and has no row yet. */
export interface Candidate { userId: string; kind: PushKind; refId: string; readyAt: number; minutes: number | null; timeZone: string | null; enabled: boolean; /** The person's first episode (F361): sent at once, outside quiet hours and the day's one push. */ first: boolean }
/** A queued row whose time has come. */
export interface DueRow { id: string; userId: string; kind: PushKind; refId: string; title: string; body: string; createdAt: number; expiresAt: number; timeZone: string | null; enabled: boolean; /** The person's first episode (F361). */ first: boolean; devices: ApnsDevice[] }

export interface PushStore {
  discover(sinceMs: number, limit: number): Promise<Candidate[]>;
  /** False when a row for this thing already exists. */
  enqueue(c: Pick<Candidate, 'userId' | 'kind' | 'refId'>, row:
    | { status: 'queued'; title: string; body: string; words: 'model' | 'plain'; notBefore: number; expiresAt: number }
    | { status: 'dropped'; reason: DropReason }, nowMs: number): Promise<boolean>;
  due(nowMs: number, limit: number): Promise<DueRow[]>;
  dayTaken(userId: string, day: string): Promise<boolean>;
  /** True only for the first claim of that person and day. A null day (the first episode, F361) takes no day and is not refused for one. */
  claim(id: string, day: string | null): Promise<boolean>;
  /** `interrupted`: the outcome is not known; the row keeps its day. Any other failure frees it. */
  finish(id: string, status: 'sent' | 'failed', reason: DropReason | 'interrupted' | null): Promise<void>;
  release(id: string, reason: RetryReason, notBeforeMs: number): Promise<void>;
  drop(id: string, reason: DropReason): Promise<void>;
  hold(id: string, notBeforeMs: number): Promise<void>;
  sweep(nowMs: number): Promise<{ interrupted: number; purged: number }>;
  removeDevice(device: ApnsDevice): Promise<void>;
}

type Reply = { data: unknown; error: { code?: string } | null };
function ok(fn: string, r: Reply): unknown {
  if (r.error) throw new Error(`${fn} failed (${r.error.code ?? 'unknown'})`);
  return r.data;
}
const iso = (ms: number) => new Date(ms).toISOString();
const ms = (v: unknown) => (v instanceof Date ? v.getTime() : Date.parse(String(v)));
const isKind = (k: unknown): k is PushKind => k === 'episodeReady' || k === 'briefReady';
/** A function that returns a table answers rows; some drivers hand one row back bare. */
const rows = (data: unknown): Array<Record<string, unknown>> => (Array.isArray(data) ? data : data && typeof data === 'object' ? [data] : []) as Array<Record<string, unknown>>;

export function supabasePushStore(db: AccessRpcClient): PushStore {
  return {
    async discover(sinceMs, limit) {
      return rows(ok('push_discover', await db.rpc('push_discover', { p_since: iso(sinceMs), p_limit: limit })))
        .filter((r) => isKind(r.kind))
        .map((r) => ({
          userId: String(r.user_id), kind: r.kind as PushKind, refId: String(r.ref_id), readyAt: ms(r.ready_at),
          minutes: typeof r.minutes === 'number' ? r.minutes : null, timeZone: typeof r.time_zone === 'string' ? r.time_zone : null, enabled: r.enabled !== false,
          first: r.kind === 'episodeReady' && r.first === true,
        }));
    },
    async enqueue(c, row, nowMs) {
      const id = ok('push_enqueue', await db.rpc('push_enqueue', row.status === 'queued'
        ? { p_user: c.userId, p_kind: c.kind, p_ref: c.refId, p_title: row.title, p_body: row.body, p_words: row.words, p_status: 'queued', p_reason: null, p_not_before: iso(row.notBefore), p_expires_at: iso(row.expiresAt) }
        : { p_user: c.userId, p_kind: c.kind, p_ref: c.refId, p_title: '', p_body: '', p_words: 'none', p_status: 'dropped', p_reason: row.reason, p_not_before: iso(nowMs), p_expires_at: iso(nowMs) }));
      return typeof id === 'string';
    },
    async due(nowMs, limit) {
      return rows(ok('push_due', await db.rpc('push_due', { p_now: iso(nowMs), p_limit: limit })))
        .filter((r) => isKind(r.kind))
        .map((r) => ({
          id: String(r.id), userId: String(r.user_id), kind: r.kind as PushKind, refId: String(r.ref_id), title: String(r.title), body: String(r.body),
          createdAt: ms(r.created_at), expiresAt: ms(r.expires_at), timeZone: typeof r.time_zone === 'string' ? r.time_zone : null, enabled: r.enabled !== false,
          first: r.kind === 'episodeReady' && r.first === true,
          devices: (Array.isArray(r.devices) ? r.devices : []).flatMap((d: unknown) => {
            const x = d as { token?: unknown; environment?: unknown };
            return typeof x?.token === 'string' && (x.environment === 'sandbox' || x.environment === 'production') ? [{ token: x.token, environment: x.environment } as ApnsDevice] : [];
          }),
        }));
    },
    async dayTaken(userId, day) {
      return ok('push_day_taken', await db.rpc('push_day_taken', { p_user: userId, p_day: day })) === true;
    },
    async claim(id, day) {
      return ok('push_claim', await db.rpc('push_claim', { p_id: id, p_day: day })) === true;
    },
    async finish(id, status, reason) {
      ok('push_finish', await db.rpc('push_finish', { p_id: id, p_status: status, p_reason: reason }));
    },
    async release(id, reason, notBeforeMs) {
      ok('push_release', await db.rpc('push_release', { p_id: id, p_reason: reason, p_not_before: iso(notBeforeMs) }));
    },
    async drop(id, reason) {
      ok('push_drop', await db.rpc('push_drop', { p_id: id, p_reason: reason }));
    },
    async hold(id, notBeforeMs) {
      ok('push_hold', await db.rpc('push_hold', { p_id: id, p_not_before: iso(notBeforeMs) }));
    },
    async sweep(nowMs) {
      const r = ok('push_sweep', await db.rpc('push_sweep', { p_now: iso(nowMs) })) as { interrupted?: unknown; purged?: unknown } | null;
      return { interrupted: Number(r?.interrupted ?? 0), purged: Number(r?.purged ?? 0) };
    },
    async removeDevice(device) {
      ok('device_remove', await db.rpc('device_remove', { p_token: device.token, p_environment: device.environment }));
    },
  };
}
