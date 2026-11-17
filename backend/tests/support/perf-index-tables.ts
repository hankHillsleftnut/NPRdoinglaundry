import type { PGlite } from '@electric-sql/pglite' with { 'resolution-mode': 'import' };
import { AGENT_BRIEF_TABLES_SQL, AGENT_INTEGRATION_TABLES_SQL } from './agent-tables.js';

/**
 * The brain's tables and columns that migration 047's indexes are on, for a
 * backend test database (which is built from this repo's migrations only).
 * Kept to the columns the indexes and the policy rewrite touch, with the
 * brain's own types (retrospect-agent 106/108, 111, 114, 121, 128/155, 142,
 * 150, 158), so an index that builds here builds on the real tables.
 */
export const PERF_INDEX_BRAIN_TABLES_SQL = `
  ${AGENT_INTEGRATION_TABLES_SQL}
  ${AGENT_BRIEF_TABLES_SQL}
  -- 108: jobs carry their person, and can end as dead letters.
  ALTER TABLE integration_jobs ADD COLUMN IF NOT EXISTS user_id UUID REFERENCES users(id) ON DELETE CASCADE;
  -- 100
  ALTER TABLE raw_content ADD COLUMN IF NOT EXISTS embedding vector(3072);
  -- 114
  ALTER TABLE raw_content ADD COLUMN IF NOT EXISTS next_attempt_at TIMESTAMPTZ;
  -- 150
  CREATE TABLE IF NOT EXISTS conversation_turns (
    id          UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id     UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    role        TEXT NOT NULL CHECK (role IN ('person', 'companion')),
    text        TEXT NOT NULL,
    raw_content_id UUID REFERENCES raw_content(id) ON DELETE SET NULL,
    used        JSONB NOT NULL DEFAULT '[]',
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
  );
  CREATE INDEX IF NOT EXISTS idx_conversation_turns_user_time ON conversation_turns (user_id, created_at DESC);
  -- 108
  CREATE TABLE IF NOT EXISTS assertions (
    id          UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id     UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    status      TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'contradicted', 'superseded', 'retired')),
    observed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    valid_to    TIMESTAMPTZ,
    origin_key  TEXT NOT NULL
  );
  -- 121
  CREATE TABLE IF NOT EXISTS question_answers (
    id      UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    answer  TEXT NOT NULL
  );
  -- 111
  CREATE TABLE IF NOT EXISTS behavior_pattern_whys (
    id      UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE
  );
  -- 142
  CREATE TABLE IF NOT EXISTS reference_items (
    id             UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id        UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    raw_content_id UUID NOT NULL REFERENCES raw_content(id) ON DELETE CASCADE,
    url            TEXT NOT NULL,
    status         TEXT NOT NULL DEFAULT 'new' CHECK (status IN ('new', 'enriched', 'failed', 'unsafe')),
    created_at     TIMESTAMPTZ NOT NULL DEFAULT now()
  );
  CREATE INDEX IF NOT EXISTS idx_reference_items_user ON reference_items (user_id, created_at DESC);
  -- 158
  CREATE TABLE IF NOT EXISTS goal_reads (
    id         UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id    UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    read_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    checked_at TIMESTAMPTZ
  );
  CREATE INDEX IF NOT EXISTS idx_goal_reads_user_read_at ON goal_reads (user_id, read_at);
`;

export async function createPerfIndexBrainTables(db: PGlite): Promise<void> {
  await db.exec(PERF_INDEX_BRAIN_TABLES_SQL);
}
