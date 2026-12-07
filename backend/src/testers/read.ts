import type { AgentDoorClient } from '../doors/agent.js';
import { BrainPortrait, mapPortrait, type Portrait } from '../you/portrait-map.js';

/**
 * The tester dashboard's reads (admin only, mounted by mountAdmin behind the
 * admin secret, on the service role). Read only: nothing here writes, starts a
 * run or calls a model.
 *
 * What it never reads: `raw_content.content` (what a person wrote or
 * connected), `goals.embedding`, tokens, or any secret column. Every column is
 * named; there is no `select('*')`. Brain content (goal titles, pattern labels,
 * the portrait) is shown on the person page and nowhere else, and is never
 * logged: a failed read logs its table and error code only.
 *
 * Each part of a page is read on its own. The brain's tables live in the same
 * database but are owned by retrospect-agent, so a column it renamed fails that
 * one part (shown on the page with its code), never the whole page.
 */

export type Part<T> = { ok: true; data: T } | { ok: false; error: string };

export interface QueryResult { data: unknown; error: { code?: string; message?: string } | null; count?: number | null }

/** The supabase-js builder calls this file makes, and nothing else (tests record them). */
export interface TesterFilter extends PromiseLike<QueryResult> {
  eq(column: string, value: unknown): TesterFilter;
  not(column: string, operator: 'is', value: null): TesterFilter;
  gte(column: string, value: unknown): TesterFilter;
  order(column: string, options: { ascending: boolean }): TesterFilter;
  limit(n: number): TesterFilter;
  range(from: number, to: number): TesterFilter;
}
export interface TesterDb {
  from(table: string): { select(columns: string, options?: { count?: 'exact'; head?: boolean }): TesterFilter };
  /** thread_spend_since (migration 041): the brain's three spend sources summed in SQL, with no row limit. */
  rpc(fn: 'thread_spend_since', args: { p_user: string; p_since: string }): PromiseLike<QueryResult>;
}

type Row = Record<string, unknown>;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
/** PostgREST answers at most 1000 rows a request on Supabase; longer reads page. */
const PAGE = 1000;
/** A person's intake is summarized from at most this many rows (the newest); the total is still exact. */
const MAX_INTAKE_ROWS = 20_000;
/** The people list's shared reads (users, used invites, devices, connections) page up to this many rows each. */
const MAX_BASE_ROWS = 50_000;
const LIST_CONCURRENCY = 6;
const AGENT = { timeoutMs: 10_000, retry: 'read' } as const;
const DAY = 86_400_000;

class ReadError extends Error {
  constructor(readonly table: string, readonly code: string) { super(`${table} read failed (${code})`); this.name = 'ReadError'; }
}

async function rows(table: string, q: PromiseLike<QueryResult>): Promise<Row[]> {
  const r = await q;
  if (r.error) throw new ReadError(table, r.error.code ?? 'unknown');
  return Array.isArray(r.data) ? (r.data as Row[]) : [];
}
async function count(table: string, q: PromiseLike<QueryResult>): Promise<number> {
  const r = await q;
  if (r.error) throw new ReadError(table, r.error.code ?? 'unknown');
  return r.count ?? 0;
}

async function part<T>(fn: () => Promise<T>, report: (err: unknown) => void): Promise<Part<T>> {
  try {
    return { ok: true, data: await fn() };
  } catch (err) {
    report(err);
    return { ok: false, error: err instanceof ReadError ? `${err.table}: ${err.code}` : 'read failed' };
  }
}

async function pool<T, R>(items: T[], n: number, fn: (t: T) => Promise<R>): Promise<R[]> {
  const out: R[] = new Array(items.length);
  let next = 0;
  await Promise.all(Array.from({ length: Math.min(n, items.length) }, async () => {
    while (next < items.length) { const i = next++; out[i] = await fn(items[i]!); }
  }));
  return out;
}

const str = (v: unknown): string | null => (typeof v === 'string' ? v : null);
const num = (v: unknown): number => (typeof v === 'number' ? v : typeof v === 'string' && v !== '' && !Number.isNaN(Number(v)) ? Number(v) : 0);
const latest = (a: string | null, b: string | null) => (!a ? b : !b ? a : Date.parse(a) >= Date.parse(b) ? a : b);

// ---------------------------------------------------------------------------
// Shapes

export interface TesterSummary {
  userId: string;
  name: string | null;
  email: string | null;
  joinedAt: string | null;
  access: string | null;
  invite: { kind: string | null; usedAt: string | null; fromUserId: string | null } | null;
  appVersion: string | null;
  lastSeenAt: string | null;
  sources: string[];
  /** Tables whose read failed, so app version, last seen or sources may be missing rather than empty. */
  unread: string[];
  items: Part<{ total: number; lastAt: string | null; failed: number }>;
  goals: Part<number>;
  lastEventAt: Part<string | null> | null;
}

export interface IntakeRow { type: string; total: number; done: number; waiting: number; failed: number; firstAt: string | null; lastAt: string | null }
export interface Intake { total: number; read: number; byType: IntakeRow[]; perDay: Array<{ day: string; n: number }> }

export interface TesterPage {
  /** True unless showContent is on: goal text, pattern labels, portrait line text and episode titles are blanked on the server.
   *  Some of it can come from Google data, which the privacy policy keeps out of staff view without the person's permission. */
  contentHidden: boolean;
  profile: Omit<TesterSummary, 'items' | 'goals' | 'lastEventAt'>;
  /** `sync` is the connection's sync state; a failed read of it is shown as failed, never as zero failures. */
  sources: Part<Array<{ provider: string; mode: string | null; status: string | null; connectedAt: string | null; lastVerifiedAt: string | null; disconnectedAt: string | null; sync: Part<{ lastSuccessAt: string | null; failuresInARow: number } | null> }>>;
  intake: Part<Intake>;
  learned: Part<{ facts: Record<string, number>; answers: number; guesses: Record<string, number>; patterns: Array<{ label: string; status: string | null }> }>;
  goals: Part<Array<{ id: string; title: string; description: string | null; status: string; lastMentionedAt: string | null; createdAt: string | null }>>;
  understanding: Part<{ version: number | null; at: string | null }>;
  portrait: Part<Portrait>;
  gaveBack: Part<{ briefs: Part<Array<{ date: string | null; kind: string | null; audio: string | null }>>; episodes: Array<{ title: string; status: string | null; at: string | null }> }>;
  /** Totals over all three of the brain's spend sources, summed in SQL; `ledgerByKind` is spend_ledger alone, newest rows. */
  spend: Part<{ last30Usd: number; totalUsd: number; ledgerByKind: Record<string, number>; ledgerRows: number; ledgerCapped: boolean }>;
  usage: Part<{ events: Array<{ name: string; kind: string; source: string; at: string; sessionId: string | null }>; byName: Record<string, number>; sessions: number }> | null;
  invitesMade: Part<Array<{ kind: string | null; createdAt: string | null; usedAt: string | null; revokedAt: string | null }>>;
}

export interface TesterReader {
  list(): Promise<TesterSummary[]>;
  /** null when no such user. */
  person(userId: string): Promise<TesterPage | null>;
}

// ---------------------------------------------------------------------------
// Pure summaries (tested on their own)

/** raw_content rows (content_type, processing_status, created_at only) as the intake stage. */
export function summarizeIntake(rs: Row[], total: number, now: number): Intake {
  const by = new Map<string, IntakeRow>();
  const days = new Map<string, number>();
  const since = now - 30 * DAY;
  for (const r of rs) {
    const type = str(r.content_type) ?? 'unknown';
    const at = str(r.created_at);
    const s = str(r.processing_status);
    const row = by.get(type) ?? { type, total: 0, done: 0, waiting: 0, failed: 0, firstAt: null, lastAt: null };
    row.total++;
    if (s === 'completed') row.done++;
    else if (s === 'failed') row.failed++;
    else row.waiting++;
    if (at) {
      row.lastAt = latest(row.lastAt, at);
      if (!row.firstAt || Date.parse(at) < Date.parse(row.firstAt)) row.firstAt = at;
      const t = Date.parse(at);
      if (t >= since) { const d = new Date(t).toISOString().slice(0, 10); days.set(d, (days.get(d) ?? 0) + 1); }
    }
    by.set(type, row);
  }
  const perDay: Intake['perDay'] = [];
  for (let t = now - 29 * DAY; t <= now; t += DAY) { const d = new Date(t).toISOString().slice(0, 10); perDay.push({ day: d, n: days.get(d) ?? 0 }); }
  return { total, read: rs.length, byType: [...by.values()].sort((a, b) => b.total - a.total), perDay };
}

/** usage_events rows as the usage part: counts by name, and sessions by distinct session id. */
export function summarizeUsage(rs: Row[]) {
  const byName: Record<string, number> = {};
  const sessions = new Set<string>();
  const events = rs.map((r) => {
    const name = str(r.name) ?? 'unknown';
    byName[name] = (byName[name] ?? 0) + 1;
    const sid = str(r.session_id);
    if (sid) sessions.add(sid);
    return { name, kind: str(r.kind) ?? 'track', source: str(r.source) ?? 'server', at: str(r.occurred_at) ?? '', sessionId: sid };
  });
  return { events: events.slice(0, 200), byName, sessions: sessions.size };
}

const tally = (rs: Row[], col: string) => rs.reduce<Record<string, number>>((m, r) => { const k = str(r[col]) ?? 'unknown'; m[k] = (m[k] ?? 0) + 1; return m; }, {});

// ---------------------------------------------------------------------------
// The reader over Supabase

export function supabaseTesterReader(deps: { db: TesterDb; agent?: AgentDoorClient; now?: () => number; report?: (err: unknown) => void; showContent?: boolean }): TesterReader {
  const show = deps.showContent === true;
  const db = deps.db;
  const now = deps.now ?? Date.now;
  const report = deps.report ?? ((err: unknown) => console.error(`[admin] testers ${err instanceof ReadError ? err.message : 'read failed'}`));

  /** Pages a read past PostgREST's 1000-row answer, newest first, up to `max` rows. */
  async function paged(table: string, cols: string, userId: string, orderBy: string, max: number): Promise<Row[]> {
    // The id breaks ties: rows from one import share a timestamp, and a tie at a page boundary would skip or repeat rows.
    return pages(table, max, (from, to) => db.from(table).select(cols).eq('user_id', userId).order(orderBy, { ascending: false }).order('id', { ascending: true }).range(from, to));
  }
  async function pages(table: string, max: number, page: (from: number, to: number) => TesterFilter): Promise<Row[]> {
    const out: Row[] = [];
    for (let from = 0; from < max; from += PAGE) {
      const page_ = await rows(table, page(from, Math.min(from + PAGE, max) - 1));
      out.push(...page_);
      if (page_.length < PAGE) break;
    }
    return out;
  }
  /** Whether usage_events exists yet (migration 048); asked once a page load. */
  async function usageTable(): Promise<boolean> {
    // One row, no count: a count would scan the whole table on every load. Empty (048 applied, flag not on yet) counts as
    // off, so the page keeps its note rather than "0 events". 42P01 / PGRST205: no such table yet.
    const r = await db.from('usage_events').select('id').limit(1);
    if (r.error) return !['42P01', 'PGRST205'].includes(r.error.code ?? '');
    return Array.isArray(r.data) && r.data.length > 0;
  }

  /**
   * The profile columns: for everyone (paged past 1000 rows, in a stable order), or for one person (scoped reads).
   * A failed devices or connections read leaves the profile up and names the table in `unread`.
   */
  async function base(userId?: string) {
    const unread: string[] = [];
    const soft = (table: string, q: Promise<Row[]>) => q.catch((e) => { report(e); unread.push(table); return [] as Row[]; });
    const scoped = (q: TesterFilter, col: string) => (userId ? q.eq(col, userId) : q);
    const read = (table: string, cols: string, col: string, orderBy: string, tiebreak: string, extra?: (q: TesterFilter) => TesterFilter) =>
      pages(table, MAX_BASE_ROWS, (from, to) => {
        const q = scoped(db.from(table).select(cols), col);
        return (extra ? extra(q) : q).order(orderBy, { ascending: false }).order(tiebreak, { ascending: true }).range(from, to);
      });
    const [users, used, devices, connections] = await Promise.all([
      read('users', 'id,email,first_name,access,created_at', 'id', 'created_at', 'id'),
      read('invites', 'kind,owner_user_id,used_by_user_id,used_at', 'used_by_user_id', 'used_at', 'id', (q) => q.not('used_by_user_id', 'is', null)),
      // devices has no id; (token, environment) is its key, and the token alone is unique enough to order by.
      soft('devices', read('devices', 'user_id,app_version,last_seen_at', 'user_id', 'last_seen_at', 'token')),
      soft('integration_connections', read('integration_connections', 'user_id,provider_id,status', 'user_id', 'connected_at', 'id')),
    ]);
    const profile = (u: Row): TesterPage['profile'] => {
      const id = String(u.id);
      const inv = used.find((i) => i.used_by_user_id === id);
      let appVersion: string | null = null;
      let lastSeenAt: string | null = null;
      for (const d of devices.filter((d) => d.user_id === id)) {
        const seen = str(d.last_seen_at);
        if (latest(lastSeenAt, seen) === seen && seen) { lastSeenAt = seen; appVersion = str(d.app_version) ?? appVersion; }
      }
      return {
        userId: id,
        name: str(u.first_name),
        email: str(u.email),
        joinedAt: str(u.created_at),
        access: str(u.access),
        invite: inv ? { kind: str(inv.kind), usedAt: str(inv.used_at), fromUserId: str(inv.owner_user_id) } : null,
        appVersion,
        lastSeenAt,
        sources: connections.filter((c) => c.user_id === id && c.status !== 'disconnected').map((c) => String(c.provider_id)).sort(),
        unread,
      };
    };
    return { users, profile };
  }

  return {
    async list() {
      const [{ users, profile }, hasUsage] = await Promise.all([base(), usageTable()]);
      return pool(users, LIST_CONCURRENCY, async (u): Promise<TesterSummary> => {
        const id = String(u.id);
        const [items, goals, lastEventAt] = await Promise.all([
          part(async () => {
            const [total, failed, last] = await Promise.all([
              count('raw_content', db.from('raw_content').select('id', { count: 'exact', head: true }).eq('user_id', id)),
              count('raw_content', db.from('raw_content').select('id', { count: 'exact', head: true }).eq('user_id', id).eq('processing_status', 'failed')),
              rows('raw_content', db.from('raw_content').select('created_at').eq('user_id', id).order('created_at', { ascending: false }).limit(1)),
            ]);
            return { total, failed, lastAt: str(last[0]?.created_at) };
          }, report),
          part(() => count('goals', db.from('goals').select('id', { count: 'exact', head: true }).eq('user_id', id).eq('is_active', true)), report),
          hasUsage
            ? part(async () => str((await rows('usage_events', db.from('usage_events').select('occurred_at').eq('user_id', id).order('occurred_at', { ascending: false }).limit(1)))[0]?.occurred_at), report)
            : Promise.resolve(null),
        ]);
        return { ...profile(u), items, goals, lastEventAt };
      });
    },

    async person(userId) {
      if (!UUID.test(userId)) return null;
      const [{ users: user, profile }, hasUsage] = await Promise.all([base(userId), usageTable()]);
      if (user.length === 0) return null;
      const t = now();

      const sources = part(async () => {
        const cs = await rows('integration_connections', db.from('integration_connections').select('id,provider_id,collection_mode,status,connected_at,last_verified_at,disconnected_at').eq('user_id', userId).order('connected_at', { ascending: false }));
        const states = await Promise.all(cs.map((c) => part(async () => {
          const st = (await rows('integration_sync_states', db.from('integration_sync_states').select('connection_id,last_success_at,consecutive_failures').eq('connection_id', c.id).limit(1)))[0];
          return st ? { lastSuccessAt: str(st.last_success_at), failuresInARow: num(st.consecutive_failures) } : null;
        }, report)));
        return cs.map((c, i) => ({
          provider: String(c.provider_id), mode: str(c.collection_mode), status: str(c.status),
          connectedAt: str(c.connected_at), lastVerifiedAt: str(c.last_verified_at), disconnectedAt: str(c.disconnected_at),
          sync: states[i]!,
        }));
      }, report);

      const intake = part(async () => {
        const total = await count('raw_content', db.from('raw_content').select('id', { count: 'exact', head: true }).eq('user_id', userId));
        const rs = await paged('raw_content', 'content_type,processing_status,created_at', userId, 'created_at', MAX_INTAKE_ROWS);
        return summarizeIntake(rs, total, t);
      }, report);

      const learned = part(async () => {
        const [facts, answers, guesses, patterns] = await Promise.all([
          paged('assertions', 'status,observed_at', userId, 'observed_at', MAX_INTAKE_ROWS),
          count('question_answers', db.from('question_answers').select('id', { count: 'exact', head: true }).eq('user_id', userId).eq('status', 'active')),
          rows('hypotheses', db.from('hypotheses').select('status').eq('user_id', userId).range(0, PAGE - 1)),
          rows('behavior_patterns', db.from('behavior_patterns').select('label,status').eq('user_id', userId).range(0, PAGE - 1)),
        ]);
        return {
          facts: tally(facts, 'status'),
          answers,
          guesses: tally(guesses, 'status'),
          patterns: patterns.map((p) => ({ label: show ? String(p.label) : '', status: str(p.status) }))
            .sort((a, b) => (a.status === 'live' ? 0 : 1) - (b.status === 'live' ? 0 : 1)),
        };
      }, report);

      const goals = part(async () => {
        // The brain's lifecycle columns first; the app's own columns if the brain's are not there.
        const full = await db.from('goals').select('id,title,description,is_active,status,last_mentioned_at,created_at').eq('user_id', userId).order('created_at', { ascending: false }).range(0, PAGE - 1);
        const gs = full.error
          ? await rows('goals', db.from('goals').select('id,title,description,is_active,created_at').eq('user_id', userId).order('created_at', { ascending: false }).range(0, PAGE - 1))
          : await rows('goals', Promise.resolve(full));
        return gs.map((g) => ({
          id: String(g.id), title: show ? String(g.title ?? '') : '', description: show ? str(g.description) : null,
          status: str(g.status) ?? (g.is_active === false ? 'inactive' : 'active'),
          lastMentionedAt: str(g.last_mentioned_at), createdAt: str(g.created_at),
        }));
      }, report);

      const understanding = part(async () => {
        const u = await rows('user_understanding', db.from('user_understanding').select('version,created_at').eq('user_id', userId).order('created_at', { ascending: false }).limit(1));
        return { version: u[0] ? num(u[0].version) : null, at: str(u[0]?.created_at) };
      }, report);

      const portrait = part(async () => {
        if (!deps.agent) throw new Error('no brain client');
        const brain = BrainPortrait.safeParse(await deps.agent.get<unknown>(`/portrait/${userId}`, AGENT));
        if (!brain.success) throw new ReadError('portrait', 'unexpected shape');
        const { portrait } = mapPortrait(brain.data);
        // The excerpts are the person's own words (contract 05 §1). The page shows only how many sources and where from,
        // so they never leave the server in this answer.
        return { ...portrait, sections: portrait.sections.map((sec) => ({ ...sec, lines: sec.lines.map((l) => ({ ...l, text: show ? l.text : '', evidence: l.evidence.map((e) => ({ ...e, excerpt: '' })) })) })) };
      }, report);

      const gaveBack = part(async () => {
        const [briefs, episodes] = await Promise.all([
          part(async () => (await rows('daily_briefs', db.from('daily_briefs').select('brief_date,kind,audio_status').eq('user_id', userId).order('brief_date', { ascending: false }).limit(30)))
            .map((b) => ({ date: str(b.brief_date), kind: str(b.kind), audio: str(b.audio_status) })), report),
          rows('podcast_episodes', db.from('podcast_episodes').select('title,status,created_at').eq('user_id', userId).order('created_at', { ascending: false }).limit(30)),
        ]);
        return {
          briefs,
          episodes: episodes.map((e) => ({ title: show ? String(e.title ?? '') : '', status: str(e.status), at: str(e.created_at) })),
        };
      }, report);

      const spend = part(async () => {
        // Totals: the same SQL sum the spend cap uses (spend_ledger, pipeline_run_traces, question_research_log), no row cap.
        const since = async (iso: string) => {
          const r = await db.rpc('thread_spend_since', { p_user: userId, p_since: iso });
          if (r.error) throw new ReadError('thread_spend_since', r.error.code ?? 'unknown');
          return num(r.data);
        };
        const [last30Usd, totalUsd, rs] = await Promise.all([
          since(new Date(t - 30 * DAY).toISOString()),
          since('1970-01-01T00:00:00.000Z'),
          paged('spend_ledger', 'at,kind,usd', userId, 'at', MAX_INTAKE_ROWS),
        ]);
        const ledgerByKind: Record<string, number> = {};
        for (const r of rs) { const k = str(r.kind) ?? 'unknown'; ledgerByKind[k] = (ledgerByKind[k] ?? 0) + num(r.usd); }
        return { last30Usd, totalUsd, ledgerByKind, ledgerRows: rs.length, ledgerCapped: rs.length >= MAX_INTAKE_ROWS };
      }, report);

      const usage = hasUsage
        ? part(async () => summarizeUsage(await paged('usage_events', 'name,kind,source,session_id,occurred_at', userId, 'occurred_at', 2000)), report)
        : Promise.resolve(null);

      const invitesMade = part(async () => (await rows('invites', db.from('invites').select('kind,created_at,used_at,revoked_at').eq('owner_user_id', userId).order('created_at', { ascending: false }).range(0, PAGE - 1)))
        .map((i) => ({ kind: str(i.kind), createdAt: str(i.created_at), usedAt: str(i.used_at), revokedAt: str(i.revoked_at) })), report);

      return {
        contentHidden: !show,
        profile: profile(user[0]!),
        sources: await sources, intake: await intake, learned: await learned, goals: await goals,
        understanding: await understanding, portrait: await portrait, gaveBack: await gaveBack,
        spend: await spend, usage: await usage, invitesMade: await invitesMade,
      };
    },
  };
}
