import type { PGlite } from '@electric-sql/pglite' with { 'resolution-mode': 'import' };

/**
 * The agent's tables the brief and guess doors read, as the agent's migrations
 * define them (retrospect-agent `supabase/migrations/128_daily_briefs.sql`,
 * `155_brief_audio.sql` and `149_hypotheses_and_dials.sql`), for a backend test database. The backend's own
 * migrations never create these: production and staging get them from the
 * agent's migrate command. Kept to the columns the doors touch, verbatim in
 * type and default, so a mapping that works here works on the real rows.
 */
export const AGENT_BRIEF_TABLES_SQL = `
  -- 128's text; in a database built from the backend's migrations the column already exists
  -- (026 adds it with DEFAULT true, as 026 leaves it in production after 128), so this is a no-op there.
  ALTER TABLE users ADD COLUMN IF NOT EXISTS daily_brief_enabled BOOLEAN NOT NULL DEFAULT false;
  ALTER TABLE users ADD COLUMN IF NOT EXISTS voice_persona TEXT;

  CREATE TABLE IF NOT EXISTS daily_briefs (
    id                     UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id                UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    brief_date             DATE NOT NULL,
    kind                   TEXT NOT NULL CHECK (kind IN ('brief', 'quiet')),
    through_line           TEXT NOT NULL,
    spine_question_id      SMALLINT,
    spine_movement         TEXT,
    items                  JSONB NOT NULL DEFAULT '[]',
    dropped                INTEGER NOT NULL DEFAULT 0,
    model_version          TEXT,
    cost_usd               NUMERIC(8, 4) NOT NULL DEFAULT 0,
    created_at             TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    audio_path             TEXT,
    audio_status           TEXT NOT NULL DEFAULT 'none' CHECK (audio_status IN ('none', 'making', 'ready', 'failed')),
    audio_duration_seconds NUMERIC(8, 2),
    audio_parts            JSONB NOT NULL DEFAULT '[]',
    audio_chars            INTEGER,
    audio_updated_at       TIMESTAMPTZ,
    UNIQUE (user_id, brief_date)
  );
  CREATE INDEX IF NOT EXISTS idx_daily_briefs_user_date ON daily_briefs(user_id, brief_date DESC);

  -- 149_hypotheses_and_dials.sql: the rows the guess doors read for ownership and status.
  CREATE TABLE IF NOT EXISTS hypotheses (
    id              UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id         UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    framework       TEXT NOT NULL,
    domain_id       TEXT,
    question        TEXT NOT NULL,
    rationale       TEXT,
    supports        JSONB NOT NULL DEFAULT '[]',
    status          TEXT NOT NULL DEFAULT 'stored' CHECK (status IN ('stored', 'offered', 'confirmed', 'declined', 'expired')),
    offered_count   INTEGER NOT NULL DEFAULT 0,
    last_offered_at TIMESTAMPTZ,
    status_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
    model_version   TEXT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
  );
`;

export async function createAgentBriefTables(db: PGlite): Promise<void> {
  await db.exec(AGENT_BRIEF_TABLES_SQL);
}

/**
 * The brain's claim tables the corrections store reads (BE1.7), kept to the
 * columns it touches, verbatim in type, check and default: `assertions`
 * (retrospect-agent `108_integration_operations_graph_v2.sql`), `question_answers`
 * (`121_question_answers.sql`), `behavior_patterns` (`111_behavior_patterns.sql`) and
 * `claim_rejections` (`148_claim_rejections.sql`, written by `apply_correction` in 152).
 * The columns left out (entities, predicates, confidences, evidence) are the
 * brain's; the door reads none of them.
 */
export const AGENT_CLAIM_TABLES_SQL = `
  CREATE TABLE IF NOT EXISTS assertions (
    id           UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id      UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    object_value JSONB,
    status       TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'contradicted', 'superseded', 'retired'))
  );

  CREATE TABLE IF NOT EXISTS question_answers (
    id           UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id      UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    answer       TEXT NOT NULL CHECK (length(btrim(answer)) > 0),
    status       TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'retired')),
    user_verdict TEXT CHECK (user_verdict IN ('confirmed', 'rejected'))
  );

  CREATE TABLE IF NOT EXISTS behavior_patterns (
    id      UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    label   TEXT NOT NULL,
    status  TEXT NOT NULL DEFAULT 'candidate' CHECK (status IN ('candidate', 'live', 'retired', 'user_rejected'))
  );

  CREATE TABLE IF NOT EXISTS claim_rejections (
    id          UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id     UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    claim_kind  TEXT NOT NULL CHECK (claim_kind IN ('fact', 'answer')),
    claim_key   TEXT NOT NULL,
    source_id   UUID,
    note        TEXT,
    UNIQUE (user_id, claim_kind, claim_key)
  );
`;

export async function createAgentClaimTables(db: PGlite): Promise<void> {
  await db.exec(AGENT_CLAIM_TABLES_SQL);
}

/**
 * `podcast_episodes` is the backend's own migration 004; the brain's
 * migration 154 (private audio, BEA.7) adds `audio_path`, which the podcasts
 * library reads (BE3.x.lib). The other columns it reads are 004's.
 */
export const AGENT_PODCAST_COLUMNS_SQL = `
  ALTER TABLE podcast_episodes ADD COLUMN IF NOT EXISTS audio_path TEXT;
`;

export async function createAgentPodcastColumns(db: PGlite): Promise<void> {
  await db.exec(AGENT_PODCAST_COLUMNS_SQL);
}

/** The shared spend ledger from the brain's migration 153. */
export async function createAgentSpendLedger(db: PGlite): Promise<void> {
  await db.exec(`
    CREATE TABLE IF NOT EXISTS spend_ledger (
      id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
      user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      at TIMESTAMPTZ NOT NULL DEFAULT now(),
      kind TEXT NOT NULL,
      usd NUMERIC(10,6) NOT NULL,
      model TEXT,
      is_test BOOLEAN NOT NULL DEFAULT false
    );
    CREATE INDEX IF NOT EXISTS idx_spend_ledger_user_at ON spend_ledger(user_id, at);
  `);
}
