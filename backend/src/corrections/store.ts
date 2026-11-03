import type { BriefDbClient } from '../briefs/store.js';

/**
 * The claims a correction can name (BE1.7), read from the shared tables the
 * brain writes, so the door can answer `not_found` for another person's claim
 * before the brain is called, and answer a repeat without calling it at all.
 * One owner-scoped read per kind: the SQL carries `user_id`, so another
 * person's id is null here, never a row.
 *
 * Columns, from the brain's migrations (retrospect-agent supabase/migrations):
 *   fact    → `assertions` (108_integration_operations_graph_v2.sql:169):
 *             `object_value JSONB`, `status TEXT CHECK IN ('active', 'contradicted', 'superseded', 'retired')`;
 *             the human text is `object_value.raw ?? .normalized ?? .text`; live = `status = 'active'`.
 *   answer  → `question_answers` (121_question_answers.sql:75):
 *             `answer TEXT`, `status TEXT CHECK IN ('active', 'retired')`; live = `status = 'active'`.
 *   pattern → `behavior_patterns` (111_behavior_patterns.sql:12):
 *             `label TEXT`, `status TEXT CHECK IN ('candidate', 'live', 'retired', 'user_rejected')`;
 *             live = not `retired` and not `user_rejected`.
 * "Live" is what the brain's own apply.ts (inactiveClaims) still counts as
 * support; a correction retires with `status = 'retired'` (152_correction_writes.sql),
 * or `user_rejected` for a pattern the person said was wrong.
 */
export type ClaimKind = 'fact' | 'answer' | 'pattern';

export interface ClaimRef {
  kind: ClaimKind;
  id: string;
}

export interface Claim {
  /** The claim in the person's words, as the brain shows it; '' when the row carries none. */
  text: string;
  /** Still believed: a correction would change something. Retired and rejected rows are found, not live. */
  live: boolean;
}

export interface CorrectionStore {
  /** The caller's claim, retired or not; null when there is no such claim of theirs. */
  claim(userId: string, ref: ClaimRef): Promise<Claim | null>;
}

const TABLES: Record<ClaimKind, { table: string; columns: string; text: (row: Record<string, unknown>) => string; live: (status: string) => boolean }> = {
  fact: {
    table: 'assertions',
    columns: 'object_value,status',
    text: (row) => {
      const value = row.object_value;
      const parsed = typeof value === 'string' ? safeJson(value) : value;
      const v = (parsed && typeof parsed === 'object' ? parsed : {}) as { raw?: unknown; normalized?: unknown; text?: unknown };
      return asText(v.raw ?? v.normalized ?? v.text);
    },
    live: (status) => status === 'active',
  },
  answer: {
    table: 'question_answers',
    columns: 'answer,status',
    text: (row) => asText(row.answer),
    live: (status) => status === 'active',
  },
  pattern: {
    table: 'behavior_patterns',
    columns: 'label,status',
    text: (row) => asText(row.label),
    live: (status) => status !== 'retired' && status !== 'user_rejected',
  },
};

const asText = (v: unknown): string => (typeof v === 'string' ? v : v === null || v === undefined ? '' : String(v));
const safeJson = (s: string): unknown => {
  try {
    return JSON.parse(s);
  } catch {
    return null;
  }
};

export function supabaseCorrectionStore(db: BriefDbClient): CorrectionStore {
  return {
    async claim(userId, ref) {
      const spec = TABLES[ref.kind];
      if (!spec) return null;
      const r = await db.from(spec.table).select(spec.columns).eq('id', ref.id).eq('user_id', userId).maybeSingle();
      if (r.error) throw new Error(`claim lookup failed (${r.error.code ?? 'unknown'})`);
      if (!r.data) return null;
      const row = r.data as Record<string, unknown>;
      return { text: spec.text(row), live: spec.live(String(row.status)) };
    },
  };
}
