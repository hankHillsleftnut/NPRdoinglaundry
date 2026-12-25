import type { Limiter } from '../doors/limits.js';
import { liveCostUsd, MAX_SESSION_SECONDS } from './price.js';
import type { LiveEngine, LiveHold, LiveSession } from './openai.js';

/**
 * Every live session this server opened, so that none outlives what it is allowed:
 *   - it is ended at MAX_SESSION_SECONDS, a few seconds after the phone should have ended it itself;
 *   - opening another ends the person's earlier one, so nobody pays for two;
 *   - a restart or a redeploy ends them all first (server.ts). Changing the switch restarts the server, so
 *     turning live voice off ends the talks that are open too.
 *
 * The door counted the longest session against the daily cap. When OpenAI says how long it really was, the
 * rest is given back.
 *
 * In memory: if the server dies without warning, the sessions it held run until the phone or OpenAI ends
 * them. Notes carry the engine, the seconds and the cost; never who, what was said or the session id.
 */
export interface LiveSessions {
  started(userId: string, session: LiveSession, engine: LiveEngine): void;
  /** Ends every open session; resolves when each has ended or could not be. */
  endAll(): Promise<void>;
  /** How many are open now. */
  count(): number;
}

/** The phone ends at MAX_SESSION_SECONDS; the server waits this much longer, so its goodbye is not cut off. */
export const GRACE_SECONDS = 5;
/** How often an ending that was not confirmed is tried, and how long between tries. */
export const END_TRIES = 3;
export const END_RETRY_MS = 5_000;

interface Open {
  userId: string;
  session: LiveSession;
  hold: LiveHold;
  cancelTimer: () => void;
  done: boolean;
  ending: Promise<void> | null;
}

export function createLiveSessions(deps: {
  limiter: Pick<Limiter, 'recordSpend' | 'refundSpend'>;
  now: () => number;
  note: (line: string) => void;
  /** Runs once after `ms`; returns how to cancel it. Real timers by default. */
  after?: (ms: number, run: () => void) => () => void;
}): LiveSessions {
  const open = new Set<Open>();
  const after = deps.after ?? ((ms, run) => {
    const t = setTimeout(run, ms);
    t.unref();
    return () => clearTimeout(t);
  });

  /** The session is over, or we have given up on it: counted once. */
  function settle(s: Open, seconds: number | null, confirmed: boolean): void {
    if (s.done) return;
    s.done = true;
    s.cancelTimer();
    open.delete(s);
    const { engine } = s.session;
    if (!confirmed) {
      deps.note(`[live] ${engine} session could not be confirmed ended`);
      return;
    }
    if (seconds === null) {
      deps.note(`[live] ${engine} session ended (length unknown, full cost kept)`);
      return;
    }
    const counted = liveCostUsd(engine, MAX_SESSION_SECONDS);
    const real = liveCostUsd(engine, seconds);
    if (real < counted) deps.limiter.refundSpend(s.userId, counted - real, deps.now());
    else deps.limiter.recordSpend(s.userId, real - counted, deps.now());
    deps.note(`[live] ${engine} session ended (${Math.round(seconds)} s, about $${real.toFixed(2)})`);
  }

  async function tryToEnd(s: Open): Promise<void> {
    for (let left = END_TRIES; left > 0 && !s.done; left--) {
      const ended = await s.hold.end().catch(() => false);
      if (s.done) return;
      if (ended) return settle(s, null, true);
      if (left > 1) await new Promise<void>((resolve) => { after(END_RETRY_MS, resolve); });
    }
    settle(s, null, false);
  }

  const end = (s: Open): Promise<void> => (s.ending ??= tryToEnd(s));

  return {
    started(userId, session, engine) {
      for (const other of open) if (other.userId === userId) void end(other);
      const s: Open = { userId, session, hold: { end: async () => false }, cancelTimer: () => undefined, done: false, ending: null };
      open.add(s);
      s.cancelTimer = after((MAX_SESSION_SECONDS + GRACE_SECONDS) * 1000, () => void end(s));
      s.hold = engine.hold(session.id, (seconds) => settle(s, seconds, true));
    },
    async endAll() {
      await Promise.all([...open].map(end));
    },
    count: () => open.size,
  };
}
