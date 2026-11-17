/**
 * When an "it's ready" push may go out (change 52, F157; contract 07 §5.1).
 * Pure: the caller passes the time and the person's zone.
 *   - never at night: 21:00 to 08:00 in the person's own zone; a push due
 *     then waits for 08:00;
 *   - at most one a day, counted in the person's own day; the episode goes
 *     before the brief;
 *   - nothing stale: an episode keeps for 48 hours, a brief until the end of
 *     its own day.
 */
export type PushKind = 'episodeReady' | 'briefReady';

export const QUIET = { startMinutes: 21 * 60, endMinutes: 8 * 60, start: '21:00', end: '08:00' } as const;
const DAY_MINUTES = 24 * 60;
const MINUTE = 60_000;
export const EPISODE_KEEPS_MS = 48 * 60 * 60 * 1000;

const formatters = new Map<string, Intl.DateTimeFormat>();
function parts(ms: number, zone: string): { day: string; minutes: number } {
  let f = formatters.get(zone);
  if (!f) {
    f = new Intl.DateTimeFormat('en-CA', { timeZone: zone, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' });
    formatters.set(zone, f);
  }
  const p: Record<string, string> = {};
  for (const { type, value } of f.formatToParts(new Date(ms))) p[type] = value;
  return { day: `${p.year}-${p.month}-${p.day}`, minutes: Number(p.hour) * 60 + Number(p.minute) };
}

/** A zone the runtime knows (`Area/City` or `UTC`). Anything else is no zone. */
export function isRealZone(zone: string | null | undefined): zone is string {
  if (typeof zone !== 'string' || zone.length > 64 || !/^(UTC|[A-Za-z_]+(?:\/[A-Za-z0-9_+-]+){1,2})$/.test(zone)) return false;
  try {
    new Intl.DateTimeFormat('en-CA', { timeZone: zone });
    return true;
  } catch {
    return false;
  }
}

/** Minutes since local midnight. */
export function localMinutes(ms: number, zone: string): number {
  return parts(ms, zone).minutes;
}

/** The person's calendar day, `YYYY-MM-DD`. */
export function localDay(ms: number, zone: string): string {
  return parts(ms, zone).day;
}

export function isQuiet(ms: number, zone: string): boolean {
  const m = localMinutes(ms, zone);
  return m >= QUIET.startMinutes || m < QUIET.endMinutes;
}

/** Now by day; at night, the next 08:00 on the person's wall clock (also across a clock change). */
export function notBefore(ms: number, zone: string): number {
  if (!isQuiet(ms, zone)) return ms;
  let at = ms - (ms % MINUTE);
  // Two passes: the second corrects the hour a clock change adds or removes in between.
  for (let pass = 0; pass < 3; pass++) {
    const wait = (QUIET.endMinutes - localMinutes(at, zone) + DAY_MINUTES) % DAY_MINUTES;
    if (wait === 0) break;
    // After a forward pass, a correction is at most an hour either way.
    at += (pass > 0 && wait > DAY_MINUTES / 2 ? wait - DAY_MINUTES : wait) * MINUTE;
  }
  return at;
}

/** The 08:00 after tonight: where a push waits when today's one has already gone. */
export function nextMorning(ms: number, zone: string): number {
  if (isQuiet(ms, zone)) return notBefore(ms, zone);
  const tonight = ms + ((QUIET.startMinutes - localMinutes(ms, zone) + DAY_MINUTES) % DAY_MINUTES) * MINUTE;
  return notBefore(tonight, zone);
}

/** The next local midnight after `ms`. */
function endOfLocalDay(ms: number, zone: string): number {
  let at = ms - (ms % MINUTE);
  for (let pass = 0; pass < 3; pass++) {
    const wait = (DAY_MINUTES - localMinutes(at, zone)) % DAY_MINUTES;
    if (wait === 0 && pass > 0) break;
    at += (wait === 0 ? DAY_MINUTES : pass > 0 && wait > DAY_MINUTES / 2 ? wait - DAY_MINUTES : wait) * MINUTE;
  }
  return at;
}

/** After this a push is stale and is dropped, never sent late. */
export function expiresAt(kind: PushKind, readyMs: number, zone: string): number {
  return kind === 'episodeReady' ? readyMs + EPISODE_KEEPS_MS : endOfLocalDay(readyMs, zone);
}

/** Of one person's pushes due now, the one to send (episode before brief, newest first) and the rest. */
export function pickForToday<T extends { kind: PushKind; createdAt: number }>(rows: T[]): { send: T; rest: T[] } {
  const ordered = [...rows].sort((a, b) => (a.kind === b.kind ? b.createdAt - a.createdAt : a.kind === 'episodeReady' ? -1 : 1));
  return { send: ordered[0]!, rest: ordered.slice(1) };
}
