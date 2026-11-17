/**
 * The "it's ready" sender (change 52, F157; contract 07 §5). One Render
 * instance, so one sender: every minute it
 *   1. finds episodes and briefs that became ready in the last day for people
 *      who have a phone registered, asks the brain for the teaser (the plain
 *      line when the brain does not answer) and queues one row each;
 *   2. sends the rows whose time has come: by day only, one a day per person
 *      (the episode before the brief), never a stale one, never for a kind
 *      the person turned off; a token Apple calls dead is removed.
 * The rules that must hold whatever this code does (one row per thing, one
 * claim per person and day) are the database's (migration 046).
 *
 * One exception, the founder's (F361: "as soon as it's ready, it should be
 * pushed"): a person's FIRST episode goes in the tick that finds it, at night
 * too, whatever else went that day, and with a fixed line (no wait on the
 * brain). It still goes once, never when the person switched episodes off,
 * and never stale. It takes no day, so the day's one push is still there for
 * everything else. Within a tick it is sent BEFORE any teaser is asked of the
 * brain, and the teasers of one tick are held to a time budget (review of
 * PR #412, M1), so a slow brain cannot hold it back.
 *
 * Finding and sending fail apart: if finding what is new fails (the database,
 * the brain), what is already queued is still sent in that tick.
 *
 * Nothing personal is logged: the one line a tick writes is counts. A failed
 * tick is reported by its error's database code or name and tried again on the
 * next one; it never stops the server.
 */
import type { ApnsClient, ApnsResult } from './apns.js';
import { EPISODE_KEEPS_MS, expiresAt, isQuiet, isRealZone, localDay, nextMorning, notBefore, pickForToday, type PushKind } from './schedule.js';
import type { Candidate, DueRow, PushStore, RetryReason } from './store.js';
import { firstEpisodeWords, payloadFor, plainWords, wordsFit } from './words.js';

export const TICK_EVERY_MS = 60_000;
/** Only what became ready this recently is picked up, so switching the sender on never announces old episodes. */
export const DISCOVER_WINDOW_MS = 24 * 60 * 60 * 1000;
/** At most this many teasers are written in one tick (each is a call to the brain). */
export const DISCOVER_LIMIT = 20;
export const DUE_LIMIT = 200;
/**
 * Teasers are asked one at a time and each may take the brain most of a minute. Once a tick has spent this
 * long on them it asks no more: what is left has no row yet, so the next tick finds it again. A tick is then
 * at most this plus one call long, and never the 15 minutes twenty slow calls would take (M1).
 */
export const TEASER_BUDGET_MS = 30_000;
/** One teaser call is given up on after this (just over the caller's own 45 s, so this only bounds its retries); the plain line goes. */
export const TEASER_CALL_MS = 50_000;
/** After Apple says "later" or refuses our key or topic, when to try that row again. */
export const RETRY_AFTER_MS: Record<RetryReason, number> = { apns_retry: 15 * 60_000, apns_auth: 30 * 60_000, apns_config: 30 * 60_000 };

/** A wrong key or topic is reported to telemetry at most this often, not once a minute. */
export const REPORT_EVERY_MS = 60 * 60_000;

export interface Teaser { title: string; body: string; source: 'model' | 'plain' }
export interface PushSenderDeps {
  store: PushStore;
  apns: ApnsClient;
  /** The brain's teaser for one ready thing. May throw; the plain line is sent then. */
  teaser: (userId: string, kind: 'episode' | 'brief', id: string) => Promise<Teaser>;
  now: () => number;
  log: (line: string) => void;
  report: (err: unknown) => void;
  /** Tests only: how long one teaser call may take (default TEASER_CALL_MS). */
  teaserCallMs?: number;
}

interface Counts { found: number; queued: number; sent: number; dropped: number; failed: number; tokensRemoved: number; wordsModel: number; wordsPlain: number }

/** An error as it may be reported: its name and database code, never its message (which can carry content). */
class PushProblem extends Error {
  constructor(what: string) {
    super(what);
    this.name = 'PushProblem';
  }
}

export function createPushSender(deps: PushSenderDeps): { tick(): Promise<void> } {
  let running = false;
  const lastReported = new Map<RetryReason, number>();

  /** The brain's teaser, or a rejection once the call has run too long (the brain's answer is then ignored). */
  function teaserInTime(cand: Candidate): Promise<Teaser> {
    let timer: ReturnType<typeof setTimeout> | undefined;
    const late = new Promise<never>((_, reject) => {
      timer = setTimeout(() => reject(new PushProblem('teaser took too long')), deps.teaserCallMs ?? TEASER_CALL_MS);
      timer.unref?.();
    });
    return Promise.race([deps.teaser(cand.userId, cand.kind === 'episodeReady' ? 'episode' : 'brief', cand.refId), late]).finally(() => clearTimeout(timer));
  }

  /**
   * What is new, and everything about it that needs no words from the brain: a first episode is queued to go
   * now, a switched-off kind or an unknown zone is dropped. Answers the rest, which wait for their teaser.
   */
  async function discover(c: Counts): Promise<Candidate[]> {
    const now = deps.now();
    const needWords: Candidate[] = [];
    for (const cand of await deps.store.discover(now - DISCOVER_WINDOW_MS, DISCOVER_LIMIT)) {
      c.found++;
      if (cand.first && cand.enabled) {
        // F361: the first episode goes now. No zone is needed (no quiet hours to work out) and the brain is not asked.
        const words = firstEpisodeWords(cand.minutes);
        if (await deps.store.enqueue(cand, { status: 'queued', title: words.title, body: words.body, words: 'plain', notBefore: now, expiresAt: cand.readyAt + EPISODE_KEEPS_MS }, now)) {
          c.queued++;
          c.wordsPlain++;
        }
        continue;
      }
      if (!cand.enabled || !isRealZone(cand.timeZone)) {
        // Decided before any words are written: nothing is asked of the brain and nothing is spent.
        if (await deps.store.enqueue(cand, { status: 'dropped', reason: cand.enabled ? 'no_zone' : 'off' }, now)) c.dropped++;
        continue;
      }
      needWords.push(cand);
    }
    return needWords;
  }

  /** Asks the brain for each one's teaser and queues it, until the tick's teaser budget is spent; the rest are found again next tick. */
  async function writeTeasers(cands: Candidate[], c: Counts): Promise<void> {
    const started = deps.now();
    for (const cand of cands) {
      if (deps.now() - started >= TEASER_BUDGET_MS) break;
      // Checked above, and again here for the type: only a known zone gets this far.
      if (!isRealZone(cand.timeZone)) continue;
      let words = plainWords(cand.kind, cand.minutes);
      let source: 'model' | 'plain' = 'plain';
      try {
        const t = await teaserInTime(cand);
        if (wordsFit(t)) {
          words = { title: t.title, body: t.body };
          source = t.source === 'model' ? 'model' : 'plain';
        }
      } catch { /* the plain line */ }
      const now = deps.now();
      const queued = await deps.store.enqueue(cand, {
        status: 'queued', title: words.title, body: words.body, words: source,
        notBefore: notBefore(now, cand.timeZone), expiresAt: expiresAt(cand.kind, cand.readyAt, cand.timeZone),
      }, now);
      if (queued) {
        c.queued++;
        if (source === 'model') c.wordsModel++; else c.wordsPlain++;
      }
    }
  }

  /**
   * A row that cannot go now. At night everything waits for the morning. When today's one push has
   * gone, an episode keeps for tomorrow morning and a brief does not. Nothing is kept past its time.
   */
  async function notNow(row: DueRow, zone: string, now: number, why: 'night' | 'day_taken', c: Counts): Promise<void> {
    const next = nextMorning(now, zone);
    const keeps = why === 'night' || row.kind === 'episodeReady';
    if (keeps && next < row.expiresAt) await deps.store.hold(row.id, next);
    else {
      await deps.store.drop(row.id, keeps ? 'stale' : 'one_a_day');
      c.dropped++;
    }
  }

  /** Sends one claimed row to every phone. Answers a reason to stop the tick (our key or topic is wrong), or null. */
  async function send(row: DueRow, day: string | null, now: number, c: Counts): Promise<RetryReason | null> {
    const note = { payload: payloadFor(row, now), expiresAt: row.expiresAt, collapseId: `${row.kind}-${day ?? 'first'}` };
    const results: ApnsResult[] = [];
    for (const device of row.devices) {
      const r = await deps.apns.send(device, note);
      results.push(r);
      if (r.outcome === 'remove') {
        await deps.store.removeDevice(device);
        c.tokensRemoved++;
      }
    }
    const any = (o: ApnsResult['outcome']) => results.some((r) => r.outcome === o);
    if (any('sent')) {
      await deps.store.finish(row.id, 'sent', null);
      c.sent++;
      return null;
    }
    c.failed++;
    if (any('unknown')) {
      // The request left and no answer came: it may have arrived. Never again, and the day stays taken (as a crash mid-send).
      await deps.store.finish(row.id, 'failed', 'interrupted');
      return null;
    }
    const again: RetryReason | null = any('config') ? 'apns_config' : any('auth') ? 'apns_auth' : any('retry') ? 'apns_retry' : null;
    if (again === null) {
      // Every phone's token was dead: there is no one to send to.
      await deps.store.finish(row.id, 'failed', 'no_device');
      return null;
    }
    await deps.store.release(row.id, again, Math.min(now + RETRY_AFTER_MS[again], Math.max(now, row.expiresAt)));
    if (again === 'apns_retry') return null;
    const refused = results.find((r) => r.outcome === 'config' || r.outcome === 'auth');
    if (now - (lastReported.get(again) ?? -Infinity) >= REPORT_EVERY_MS) {
      lastReported.set(again, now);
      deps.report(new PushProblem(`apns refused the request (${again}, ${refused?.status ?? 0} ${refused?.reason ?? 'no reason'})`));
    }
    return again;
  }

  /**
   * Sends what is due. `firstOnly` is the pass before the teasers: only first episodes, and every other row is
   * left exactly as it is for the full pass. Answers true when the tick should stop (our key or topic is wrong).
   */
  async function deliver(c: Counts, firstOnly: boolean): Promise<boolean> {
    const started = deps.now();
    const byPerson = new Map<string, DueRow[]>();
    for (const row of await deps.store.due(started, DUE_LIMIT)) {
      if (firstOnly && !row.first) continue;
      byPerson.set(row.userId, [...(byPerson.get(row.userId) ?? []), row]);
    }
    for (const rows of byPerson.values()) {
      // The clock is read per person: a pass that takes minutes must not send by the time it started at.
      const now = deps.now();
      const zone = rows[0]!.timeZone;
      const live: DueRow[] = [];
      const urgent: DueRow[] = [];
      for (const row of rows) {
        const why = !row.enabled ? 'off' : !row.first && !isRealZone(zone) ? 'no_zone' : row.expiresAt <= now ? 'stale' : row.devices.length === 0 ? 'no_device' : null;
        if (why === null && row.first) urgent.push(row);
        else if (why === null) live.push(row);
        else {
          await deps.store.drop(row.id, why);
          c.dropped++;
        }
      }
      // F361: the first episode goes now, at night too, and outside the day's one push (a claim with no day).
      // The claim still re-reads the switch, and a refused or failed send is retried like any other.
      for (const row of urgent) {
        if (!(await deps.store.claim(row.id, null))) continue;
        if (await send(row, null, now, c)) return true;
      }
      if (!live.length || !isRealZone(zone)) continue;
      if (isQuiet(now, zone)) {
        // The zone changed since it was queued, or the tick ran late: it waits for the morning like any other.
        for (const row of live) await notNow(row, zone, now, 'night', c);
        continue;
      }
      const day = localDay(now, zone);
      const { send: first, rest } = pickForToday(live);
      if (await deps.store.dayTaken(first.userId, day)) {
        for (const row of live) await notNow(row, zone, now, 'day_taken', c);
        continue;
      }
      // The claim re-reads the switch; a refused claim (switched off this second, or the day just taken) leaves
      // every row queued and the next tick sorts them out.
      if (!(await deps.store.claim(first.id, day))) continue;
      const before = c.sent;
      const stop = await send(first, day, now, c);
      // The others give way only once today's one has really gone (or may have): if it failed, a brief still has its chance.
      if (c.sent > before || (await deps.store.dayTaken(first.userId, day))) {
        for (const row of rest) await notNow(row, zone, now, 'day_taken', c);
      }
      if (stop) return true;
    }
    return false;
  }

  /** The store's errors carry a function name and a database code only; anything else is reported by name. */
  const problem = (err: unknown) => deps.report(err instanceof Error && /^[a-z_]+ failed \([\w-]+\)$/.test(err.message) ? err : new PushProblem(err instanceof Error ? err.name : 'unknown'));

  return {
    async tick() {
      if (running) return;
      running = true;
      const c: Counts = { found: 0, queued: 0, sent: 0, dropped: 0, failed: 0, tokensRemoved: 0, wordsModel: 0, wordsPlain: 0 };
      try {
        const swept = await deps.store.sweep(deps.now());
        c.failed += swept.interrupted;
        // 1. What is new. A failure here is reported and what is already queued is still sent below.
        let needWords: Candidate[] = [];
        try { needWords = await discover(c); } catch (err) { problem(err); }
        // 2. First episodes go now, before the brain is asked for anything (F361; M1).
        if (await deliver(c, true)) return;
        // 3. The teasers, within the tick's budget.
        try { await writeTeasers(needWords, c); } catch (err) { problem(err); }
        // 4. Everything else that is due.
        await deliver(c, false);
      } catch (err) {
        problem(err);
      } finally {
        running = false;
        if (Object.values(c).some((n) => n > 0)) {
          deps.log(`[push] found=${c.found} queued=${c.queued} sent=${c.sent} dropped=${c.dropped} failed=${c.failed} tokens_removed=${c.tokensRemoved} words_model=${c.wordsModel} words_plain=${c.wordsPlain}`);
        }
      }
    },
  };
}

/** Starts the minute tick. Returns a stop function. */
export function startPushSender(sender: { tick(): Promise<void> }, every?: (run: () => void, ms: number) => () => void): () => void {
  const run = () => { void sender.tick(); };
  const schedule = every ?? ((fn, ms) => {
    const t = setInterval(fn, ms);
    t.unref();
    return () => clearInterval(t);
  });
  run();
  return schedule(run, TICK_EVERY_MS);
}

export type { PushKind };
