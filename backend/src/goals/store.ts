import type { BriefQueryResult } from '../briefs/store.js';

/** The person-level goal_reads row; unchecked `read` is never selected. */
export interface GoalReadRow {
  asOf: string;
  checked: unknown;
}

export interface GoalStore {
  latestChecked(userId: string): Promise<GoalReadRow | null>;
}

interface GoalFilter {
  eq(column: string, value: unknown): GoalFilter;
  not(column: string, operator: 'is', value: null): GoalFilter;
  order(column: string, options: { ascending: boolean }): GoalFilter;
  limit(n: number): GoalFilter;
  maybeSingle(): PromiseLike<BriefQueryResult>;
}

export interface GoalDbClient {
  from(table: string): { select(columns: string): GoalFilter };
}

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
  };
}
