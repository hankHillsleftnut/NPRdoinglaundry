import type { BriefQueryResult } from '../briefs/store.js';

/** The person-level goal_reads row; unchecked `read` is never selected. */
export interface GoalReadRow {
  asOf: string;
  checked: unknown;
}

/** One piece of the person's own evidence a checked line cites, as the app shows it. */
export interface ResolvedEvidence { kind: string; at: string; text: string }

export interface GoalStore {
  latestChecked(userId: string): Promise<GoalReadRow | null>;
  /**
   * What the cites (`fact:<id>`, `ex:<id>`, `ans:<id>`, `hyp:<id>`, `goal:<id>`) point at, read from this person's rows
   * only. A cite with no row (forgotten, someone else's, malformed) is simply absent from the map.
   */
  evidence(userId: string, cites: readonly string[]): Promise<Map<string, ResolvedEvidence>>;
}

interface GoalFilter extends PromiseLike<BriefQueryResult> {
  eq(column: string, value: unknown): GoalFilter;
  not(column: string, operator: 'is', value: null): GoalFilter;
  in(column: string, values: unknown[]): GoalFilter;
  order(column: string, options: { ascending: boolean }): GoalFilter;
  limit(n: number): GoalFilter;
  maybeSingle(): PromiseLike<BriefQueryResult>;
}

export interface GoalDbClient {
  from(table: string): { select(columns: string): GoalFilter };
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const CHUNK = 100;
type Row = Record<string, unknown>;

/** The brain's `factText` (retrospect-agent src/goals/read.ts): the stored words, never re-worded. */
function factText(v: unknown): string {
  if (typeof v === 'string') return v;
  const o = (v ?? {}) as { raw?: unknown; normalized?: unknown };
  return typeof o.raw === 'string' ? o.raw : typeof o.normalized === 'string' ? o.normalized : JSON.stringify(v ?? '');
}

const iso = (v: unknown): string | null => {
  if (typeof v !== 'string' && !(v instanceof Date)) return null;
  const t = new Date(v).getTime();
  return Number.isNaN(t) ? null : new Date(t).toISOString();
};

/**
 * How each cite prefix is read: the table, its id column, the columns, any extra filter, and the item as the brain built
 * it for the model (retrospect-agent src/goals/read.ts `buildEvidence`, and `recheck` in read-check.ts), so a cite
 * resolves to the same words the line was checked against. `at` is the item's own date.
 */
const SOURCES: Record<string, { table: string; id: string; cols: string; where?: (f: GoalFilter) => GoalFilter; item(r: Row): { kind: string; at: unknown; text: string } }> = {
  fact: { table: 'assertions', id: 'id', cols: 'id,predicate,object_value,created_at', where: (f) => f.eq('status', 'active'), item: (r) => ({ kind: String(r.predicate), at: r.created_at, text: factText(r.object_value) }) },
  ex: { table: 'assertion_evidence', id: 'id', cols: 'id,excerpt,created_at', item: (r) => ({ kind: 'excerpt', at: r.created_at, text: typeof r.excerpt === 'string' ? r.excerpt : '' }) },
  ans: { table: 'current_answers', id: 'answer_id', cols: 'answer_id,domain_id,answer,last_moved_at', item: (r) => ({ kind: `answer_${String(r.domain_id)}`, at: r.last_moved_at, text: String(r.answer ?? '') }) },
  hyp: { table: 'hypotheses', id: 'id', cols: 'id,question,status,status_at', where: (f) => f.in('status', ['confirmed', 'declined']), item: (r) => ({ kind: 'hypothesis', at: r.status_at, text: `${String(r.question)} (they said ${r.status === 'confirmed' ? 'yes' : 'no'})` }) },
  goal: { table: 'goals', id: 'id', cols: 'id,title,description,created_at', item: (r) => ({ kind: 'goal_title', at: r.created_at, text: r.description ? `${String(r.title)} — ${String(r.description)}` : String(r.title) }) },
};

export function supabaseGoalStore(db: GoalDbClient): GoalStore {
  return {
    async latestChecked(userId) {
      const r = await db.from('goal_reads').select('checked,checked_at')
        .eq('user_id', userId).not('checked_at', 'is', null)
        .order('checked_at', { ascending: false }).order('id', { ascending: false })
        .limit(1).maybeSingle();
      if (r.error) throw new Error(`goals read failed (${r.error.code ?? 'unknown'})`);
      if (!r.data) return null;
      const row = r.data as { checked: unknown; checked_at: string | Date };
      return { asOf: new Date(row.checked_at).toISOString(), checked: row.checked };
    },
    async evidence(userId, cites) {
      const byPrefix = new Map<string, Set<string>>();
      for (const cite of cites) {
        const at = cite.indexOf(':');
        const prefix = cite.slice(0, at), id = cite.slice(at + 1);
        if (at < 0 || !Object.hasOwn(SOURCES, prefix) || !UUID.test(id)) continue;
        (byPrefix.get(prefix) ?? byPrefix.set(prefix, new Set()).get(prefix)!).add(id);
      }
      const found = new Map<string, ResolvedEvidence>();
      for (const [prefix, ids] of byPrefix) {
        const source = SOURCES[prefix]!;
        const all = [...ids];
        for (let i = 0; i < all.length; i += CHUNK) {
          // Always this person's rows: a cite naming someone else's id finds nothing.
          let q = db.from(source.table).select(source.cols).eq('user_id', userId).in(source.id, all.slice(i, i + CHUNK));
          if (source.where) q = source.where(q);
          const r = await q;
          if (r.error) throw new Error(`goals evidence failed (${prefix}, ${r.error.code ?? 'unknown'})`);
          for (const row of (r.data ?? []) as Row[]) {
            const item = source.item(row), at = iso(item.at);
            if (at && item.text.trim()) found.set(`${prefix}:${String(row[source.id])}`, { kind: item.kind, at, text: item.text });
          }
        }
      }
      return found;
    },
  };
}
