/**
 * The structured log for `/v2` doors: one JSON line per request on stdout.
 *
 * Privacy is enforced here, not by convention (context.md §3: counts and types
 * only, never a person's words). The line has a fixed set of fields, none of
 * which is free text:
 *   - numbers are numbers (non-finite becomes null), including the size and
 *     counts a door may add (`sizeBytes`, `events`, `requests`, `failures`,
 *     `crashes`, `nulledFields`, `dropped`); `reuse` is written only as `true`;
 *   - `code` must be one of the contract's error codes (a closed list);
 *   - `dbCode` (internal errors from the database) must look like a Postgres error code, capitals and digits only;
 *   - `userId` must be a UUID, or null on public doors (sign-in, waitlist);
 *   - `appVersion` must be digits and dots, like `1.0 (42)`;
 *   - anything that fails its check is written as "invalid";
 *   - anything else passed in, even through a cast, is dropped.
 * `door` is the one string that is only shape-checked (a short lowercase
 * slug): door names are constants in the code, never request data, so that
 * check guards against a mistake, not against content.
 * So a caller can't leak an entry, a message or an agent error through this
 * log even by mistake. tests/door-log.test.ts holds the field list fixed.
 *
 * Writing never throws: a logging failure must never affect a request.
 */

import { DOOR_ERROR_CODES, type DoorErrorCode } from '../doors/errors.js';

export { DOOR_ERROR_CODES, type DoorErrorCode };

/** The only words a log line may use for who called (see `callerKind`). */
export const CALLER_KINDS = ['app', 'curl', 'python', 'browser', 'none', 'other'] as const;
export type CallerKind = (typeof CALLER_KINDS)[number];

/**
 * A User-Agent reduced to one fixed word, so a log can tell the phone app from a script or a monitor
 * without keeping the header (B07: /v2/meta was polled every 2-5 s and nothing in the log said by whom).
 * The app's requests go through URLSession, which says `<bundle name>/<build> CFNetwork/... Darwin/...`.
 */
export function callerKind(userAgent: unknown): CallerKind {
  if (typeof userAgent !== 'string' || userAgent.trim() === '') return 'none';
  if (/CFNetwork\//.test(userAgent)) return 'app';
  if (/^curl\//i.test(userAgent)) return 'curl';
  if (/^python/i.test(userAgent)) return 'python';
  if (/^Mozilla\//.test(userAgent)) return 'browser';
  return 'other';
}

const KNOWN_CODES: ReadonlySet<string> = new Set(DOOR_ERROR_CODES);

export interface DoorLogLine {
  /** The door's name, a constant in the code, e.g. `entries.create`. */
  door: string;
  /** null on public doors, where there is no signed-in user. */
  userId: string | null;
  status: number;
  /** The contract's error code on failure, e.g. `rate_limited`. */
  code?: DoorErrorCode;
  /** Total time in the door, milliseconds. */
  ms: number;
  /** Time waiting on the agent, milliseconds. */
  agentMs?: number;
  /** Model spend the agent reported for this request, dollars. */
  costUsd?: number;
  /** The X-App-Version header, e.g. `1.0 (42)`. Optional until BE0.10 requires it. */
  appVersion?: string;
  /** Size of what a door stored, bytes (diagnostics reports). */
  sizeBytes?: number;
  /** How many events, requests, failures and crashes a stored report holds (diagnostics). */
  events?: number;
  requests?: number;
  failures?: number;
  crashes?: number;
  /** How many fields of a stored report were dropped as malformed (diagnostics). */
  nulledFields?: number;
  /** How many items the door left out of its answer because the contract has no name for them (guesses). */
  dropped?: number;
  /** entries.create: 1 when the entry's createdAt was ahead of the server by more than the allowed skew and was clamped. */
  clockSkew?: number;
  sources?: number;
  connected?: number;
  needsYou?: number;
  syncing?: number;
  unknownStatus?: number;

  /** auth.refresh only: a rotated refresh token was used again (a possible stolen copy). Written only when true. */
  reuse?: boolean;

  /**
   * meta only (B07): what kind of caller asked, from the User-Agent, as one of a fixed set of words
   * (`app`, `curl`, `python`, `browser`, `none`, `other`); never the header itself.
   */
  client?: CallerKind;

  /** Internal errors from the database only: its error code (five characters like `42883`, or `PGRST202`), never a message or a value. */
  dbCode?: string;
}

/** The numeric size and count fields a door may add to its line (DoorSpec.logCounts). */
export type DoorLogCounts = Pick<DoorLogLine, 'sizeBytes' | 'events' | 'requests' | 'failures' | 'crashes' | 'nulledFields' | 'dropped' | 'clockSkew' | 'sources' | 'connected' | 'needsYou' | 'syncing' | 'unknownStatus'>;
export const DOOR_LOG_COUNT_FIELDS = ['sizeBytes', 'events', 'requests', 'failures', 'crashes', 'nulledFields', 'dropped', 'clockSkew', 'sources', 'connected', 'needsYou', 'syncing', 'unknownStatus'] as const;

/** The only fields a door log line can have, in output order. */
export const DOOR_LOG_FIELDS = [
  'door', 'userId', 'status', 'code', 'ms', 'agentMs', 'costUsd', 'appVersion', 'sizeBytes', 'events', 'requests', 'failures', 'crashes', 'nulledFields',
  'dropped', 'clockSkew', 'sources', 'connected', 'needsYou', 'syncing', 'unknownStatus', 'reuse', 'client', 'dbCode',
] as const;

// Compile-time: DOOR_LOG_FIELDS and DoorLogLine name exactly the same keys.
type Same<A, B> = [A] extends [B] ? ([B] extends [A] ? true : false) : false;
const fieldsMatchType: Same<(typeof DOOR_LOG_FIELDS)[number], keyof DoorLogLine> = true;
void fieldsMatchType;

/** The X-App-Version header's shape (`1.0 (42)`); anything else is never logged or stored. */
export const APP_VERSION_PATTERN = /^\d{1,4}(\.\d{1,4}){0,2}( \(\d{1,8}(\.\d{1,8}){0,2}\))?$/;

const PATTERNS: Record<'door' | 'userId' | 'appVersion', RegExp> = {
  door: /^[a-z][a-z0-9._-]{0,63}$/,
  userId: /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i,
  appVersion: APP_VERSION_PATTERN,
};

/** A Postgres error code (SQLSTATE) or a PostgREST one: capitals and digits, 5 to 8 characters. */
export const DB_CODE_PATTERN = /^[A-Z0-9]{5,8}$/;

/**
 * The database's error code from a store failure, or undefined. Stores throw `<what> failed (<code>)`
 * (check() in the stores); only the code is taken, and the log line re-checks its shape.
 */
export function databaseCodeOf(err: unknown): string | undefined {
  return err instanceof Error ? /failed \(([A-Z0-9]{5,8})\)$/.exec(err.message)?.[1] : undefined;
}

const INVALID = 'invalid';

function safeString(field: keyof typeof PATTERNS, value: unknown): string {
  return typeof value === 'string' && PATTERNS[field].test(value) ? value : INVALID;
}

function safeNumber(value: unknown): number | null {
  return typeof value === 'number' && Number.isFinite(value) ? value : null;
}

/** Builds the line exactly as it will be written; exported for tests. */
export function doorLogLine(entry: DoorLogLine): Record<string, string | number | boolean | null> {
  const line: Record<string, string | number | boolean | null> = {
    door: safeString('door', entry.door),
    userId: entry.userId === null ? null : safeString('userId', entry.userId),
    status: safeNumber(entry.status),
  };
  if (entry.code !== undefined) {
    line.code = typeof entry.code === 'string' && KNOWN_CODES.has(entry.code) ? entry.code : INVALID;
  }
  line.ms = safeNumber(entry.ms);
  if (entry.agentMs !== undefined) line.agentMs = safeNumber(entry.agentMs);
  if (entry.costUsd !== undefined) line.costUsd = safeNumber(entry.costUsd);
  if (entry.appVersion !== undefined) line.appVersion = safeString('appVersion', entry.appVersion);
  for (const field of DOOR_LOG_COUNT_FIELDS) {
    if (entry[field] !== undefined) line[field] = safeNumber(entry[field]);
  }
  if (entry.reuse === true) line.reuse = true;
  if (entry.client !== undefined) line.client = (CALLER_KINDS as readonly string[]).includes(entry.client) ? entry.client : INVALID;
  if (entry.dbCode !== undefined) line.dbCode = typeof entry.dbCode === 'string' && DB_CODE_PATTERN.test(entry.dbCode) ? entry.dbCode : INVALID;
  return line;
}

export function createLog(write: (line: string) => void = (line) => { process.stdout.write(line); }) {
  return {
    door(entry: DoorLogLine): void {
      try {
        write(`${JSON.stringify(doorLogLine(entry))}\n`);
      } catch {
        // Nowhere safe to report it; dropping one log line beats failing a request.
      }
    },
  };
}

export const log = createLog();
