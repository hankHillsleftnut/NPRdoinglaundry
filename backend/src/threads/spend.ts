import type { CostLine } from './breaks.js';

/**
 * Topic-break model calls under the person's daily spend cap (review M2). The cap and the
 * ledger are the brain's (retrospect-agent 153_spend_ledger, spend-guard's 24-hour window and
 * USER_DAILY_SPEND_CAP_USD): the backend reads the same rows and writes its own lines as kind
 * 'thread_break', so one person's journal sends can never spend past the cap the brain enforces.
 */
export interface SpendGate {
  /** Under the cap for the last 24 hours. A failed read is "no": the send goes on without the topic check. */
  allowed(userId: string, nowIso: string): Promise<boolean>;
  /** Writes one ledger row per priced call. Never throws into the send. */
  record(userId: string, lines: CostLine[], nowIso: string): Promise<void>;
}

type DbResult = { data: unknown; error: { code?: string } | null };
interface LedgerQuery extends PromiseLike<DbResult> {
  eq(column: string, value: unknown): LedgerQuery;
  gte(column: string, value: unknown): LedgerQuery;
}
export interface LedgerDbClient {
  from(table: 'spend_ledger'): { select(columns: string): LedgerQuery; insert(rows: Record<string, unknown>[]): PromiseLike<DbResult> };
}

export const THREAD_BREAK_SPEND_KIND = 'thread_break';

export function supabaseSpendGate(db: LedgerDbClient, capUsd: number, log: (line: string) => void = () => undefined): SpendGate {
  return {
    async allowed(userId, nowIso) {
      if (!(capUsd > 0)) return true;
      const since = new Date(Date.parse(nowIso) - 24 * 3600e3).toISOString();
      try {
        const r = await db.from('spend_ledger').select('usd').eq('user_id', userId).gte('at', since);
        if (r.error || !Array.isArray(r.data)) return false;
        const spent = r.data.reduce((sum: number, row) => sum + Number((row as { usd?: unknown }).usd ?? 0), 0);
        return spent < capUsd;
      } catch {
        return false;
      }
    },
    async record(userId, lines, nowIso) {
      const rows = lines.filter((l) => l.usd > 0).map((l) => ({ user_id: userId, at: nowIso, kind: THREAD_BREAK_SPEND_KIND, usd: Number(l.usd.toFixed(6)), model: l.model }));
      if (!rows.length) return;
      try {
        const r = await db.from('spend_ledger').insert(rows);
        if (r.error) log(`[threads] spend ledger write failed (${r.error.code ?? 'unknown'})`);
      } catch {
        log('[threads] spend ledger write failed');
      }
    },
  };
}
