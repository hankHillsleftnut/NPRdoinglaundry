import { doorLogLine, type DoorLogLine } from '../utils/log.js';

/**
 * Usage events (migration 048): how testers use the app, kept in our own
 * database for the tester dashboard (founder's choice, 6 Dec, over PostHog and
 * the other event tools).
 *
 * The server's half mirrors the door log: every line utils/log.ts writes to
 * stdout is also kept as one `track` row named after the door, with the line's
 * checked fields as properties. Because the row is built from doorLogLine's
 * output, it can carry nothing the log can't (no words, no free text).
 *
 * Writing is batched and never throws: a lost usage row must never slow or
 * fail a request. Off unless USAGE_EVENTS_ENABLED is exactly "true", so the
 * code can deploy before migration 048 is applied.
 */

export interface UsageRow {
  user_id: string | null;
  source: 'server' | 'app';
  kind: 'identify' | 'screen' | 'track';
  name: string;
  properties: Record<string, string | number | boolean | null>;
  app_version: string | null;
  /** One opening of the app; app events only. */
  session_id?: string;
  occurred_at: string;
}

/** Doors not kept: /v2/meta is polled every few seconds (B07) and says nothing about use; /v2/events is how events arrive. */
export const SKIPPED_DOORS: ReadonlySet<string> = new Set(['meta', 'events.create']);

const NAME = /^[a-z][a-z0-9._-]{0,63}$/;
/** A store error whose code (utils: `<what> failed (<code>)`) is a refusal of one row: classes 22 and 23. */
const ROW_LEVEL = /failed \((2[23][0-9A-Z]{3})\)$/;

/** The row for one door log line, or null when the line isn't kept. */
export function rowFromDoorLine(entry: DoorLogLine, nowMs: number): UsageRow | null {
  const line = doorLogLine(entry);
  const name = line.door;
  if (typeof name !== 'string' || name === 'invalid' || !NAME.test(name) || SKIPPED_DOORS.has(name)) return null;
  const { door: _door, userId, appVersion, ...properties } = line;
  return {
    user_id: typeof userId === 'string' && userId !== 'invalid' ? userId : null,
    source: 'server',
    kind: 'track',
    name,
    properties,
    app_version: typeof appVersion === 'string' && appVersion !== 'invalid' ? appVersion : null,
    occurred_at: new Date(nowMs).toISOString(),
  };
}

export interface UsageWriterOptions {
  insert: (rows: UsageRow[]) => Promise<void>;
  /** Told about failed writes at most once per `reportEveryMs`, with the rows lost so far. */
  report: (err: unknown, dropped: number) => void;
  reportEveryMs?: number;
  now?: () => number;
  /** How often queued rows are written; 5 s by default. */
  flushEveryMs?: number;
  /** Rows written per insert; 200 by default. */
  batchSize?: number;
  /** The most rows kept waiting; the oldest go first past it. 5,000 by default. */
  maxQueue?: number;
  every?: (run: () => void, ms: number) => () => void;
}

export interface UsageWriter {
  record(row: UsageRow): void;
  flush(): Promise<void>;
  stop(): void;
  /** Rows dropped because the queue was full or a write failed, since start. */
  dropped(): number;
}

export function createUsageWriter(opts: UsageWriterOptions): UsageWriter {
  const batchSize = opts.batchSize ?? 200;
  const maxQueue = opts.maxQueue ?? 5000;
  let queue: UsageRow[] = [];
  let lost = 0;
  let flushing: Promise<void> | null = null;
  const now = opts.now ?? Date.now;
  const reportEveryMs = opts.reportEveryMs ?? 60_000;
  let lastReport = -Infinity;
  // At most one report a minute, with the running count of lost rows, so an outage is one alert, not thousands.
  const reportThrottled = (err: unknown) => {
    const t = now();
    if (t - lastReport < reportEveryMs) return;
    lastReport = t;
    opts.report(err, lost);
  };

  const flushOnce = async () => {
    while (queue.length > 0) {
      const batch = queue.slice(0, batchSize);
      queue = queue.slice(batch.length);
      try {
        await opts.insert(batch);
      } catch (err) {
        // Only a row-level refusal (22xxx bad value, 23xxx foreign key or check, say a person deleted before the
        // flush) is worth a row-at-a-time retry. A missing table (42P01), an outage or a timeout would fail every
        // row again: 200 calls every 5 s.
        if (batch.length === 1 || !ROW_LEVEL.test(err instanceof Error ? err.message : '')) {
          lost += batch.length;
          reportThrottled(err);
          return;
        }
        let failed = 0;
        for (const row of batch) {
          try {
            await opts.insert([row]);
          } catch {
            failed += 1;
          }
        }
        lost += failed;
        if (failed > 0) reportThrottled(err);
        if (failed === batch.length) return;
      }
    }
  };

  const flush = () => {
    if (!flushing) flushing = flushOnce().finally(() => { flushing = null; });
    return flushing;
  };

  const every = opts.every ?? ((fn, ms) => {
    const t = setInterval(fn, ms);
    t.unref();
    return () => clearInterval(t);
  });
  const stop = every(() => { void flush(); }, opts.flushEveryMs ?? 5000);

  return {
    record(row) {
      queue.push(row);
      if (queue.length > maxQueue) {
        lost += queue.length - maxQueue;
        queue = queue.slice(queue.length - maxQueue);
      }
      if (queue.length >= batchSize) void flush();
    },
    flush,
    stop,
    dropped: () => lost,
  };
}

/** The door log, also kept as usage rows. The stdout line is written first and exactly as before. */
export function withUsage(
  base: { door(line: DoorLogLine): void },
  writer: Pick<UsageWriter, 'record'>,
  now: () => number,
): { door(line: DoorLogLine): void } {
  return {
    door(line) {
      base.door(line);
      try {
        const row = rowFromDoorLine(line, now());
        if (row) writer.record(row);
      } catch {
        // Keeping a usage row must never affect a request.
      }
    },
  };
}

export function usageEventsEnabled(value: string | undefined): boolean {
  return value === 'true';
}

export const USAGE_RETENTION_DAYS = 90;
export const USAGE_PURGE_EVERY_MS = 24 * 60 * 60 * 1000;

/** The 90-day rule: once at start, then daily. A failed run is reported and retried next time. */
export const USAGE_PURGE_BATCH = 50_000;
/** The most batches one run deletes, so a huge backlog is cleared over a few days rather than in one long run. */
export const USAGE_PURGE_MAX_BATCHES = 20;

export function startUsagePurge(opts: {
  /** Deletes up to `batch` events older than the cutoff; returns how many went. */
  purge: (cutoffIso: string, batch: number) => Promise<number>;
  now: () => number;
  report: (err: unknown) => void;
  every?: (run: () => void, ms: number) => () => void;
}): () => void {
  const run = () => {
    const cutoff = new Date(opts.now() - USAGE_RETENTION_DAYS * 24 * 60 * 60 * 1000).toISOString();
    const drain = async () => {
      let total = 0;
      for (let i = 0; i < USAGE_PURGE_MAX_BATCHES; i++) {
        const removed = await opts.purge(cutoff, USAGE_PURGE_BATCH);
        total += removed;
        if (removed < USAGE_PURGE_BATCH) break;
      }
      return total;
    };
    drain().then(
      (removed) => { if (removed > 0) console.log(`[usage] removed ${removed} events older than ${USAGE_RETENTION_DAYS} days`); },
      (err: unknown) => opts.report(err),
    );
  };
  const every = opts.every ?? ((fn, ms) => {
    const t = setInterval(fn, ms);
    t.unref();
    return () => clearInterval(t);
  });
  run();
  return every(run, USAGE_PURGE_EVERY_MS);
}

/**
 * On SIGTERM (a deploy or restart), write what is queued, for at most `timeoutMs`, then let the signal end the
 * process as it would have without this handler. Without it, up to five seconds of events are lost on every deploy.
 */
export function flushOnShutdown(writer: Pick<UsageWriter, 'flush' | 'stop'>, timeoutMs = 3000, proc: NodeJS.Process = process): void {
  proc.once('SIGTERM', () => {
    writer.stop();
    const timeout = new Promise<void>((resolve) => { setTimeout(resolve, timeoutMs).unref(); });
    void Promise.race([writer.flush().catch(() => undefined), timeout]).then(() => {
      proc.kill(proc.pid, 'SIGTERM');
    });
  });
}
