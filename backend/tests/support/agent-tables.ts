import type { PGlite } from '@electric-sql/pglite' with { 'resolution-mode': 'import' };

/** The archive rows owned by the brain's migration 108; no backend migration. */
export const AGENT_IMPORT_TABLES_SQL = `
CREATE TABLE IF NOT EXISTS integration_imports (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    connection_id UUID NOT NULL REFERENCES integration_connections(id) ON DELETE CASCADE,
    storage_path TEXT NOT NULL,
    original_filename TEXT NOT NULL,
    content_type TEXT NOT NULL,
    byte_size BIGINT NOT NULL,
    sha256 TEXT,
    status TEXT NOT NULL DEFAULT 'awaiting_upload'
        CHECK (status IN ('awaiting_upload', 'uploaded', 'queued', 'processing', 'completed', 'failed', 'deleted')),
    uploaded_at TIMESTAMPTZ,
    completed_at TIMESTAMPTZ,
    error_message TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (connection_id, sha256)
);
`;

/** Brain migration 106 columns, only the source_payloads FK omitted. Production also has 108 (integration_jobs.user_id and idempotency_key NOT NULL, dead_letter status), which these inserts do not model; see pipeline/followups.md. */
export const AGENT_INTEGRATION_TABLES_SQL = `
CREATE TABLE IF NOT EXISTS integration_connections (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    provider_id TEXT NOT NULL,
    collection_mode TEXT NOT NULL CHECK (collection_mode IN ('native_ios', 'oauth_api', 'data_export')),
    status TEXT NOT NULL DEFAULT 'connected'
        CHECK (status IN ('connected', 'action_required', 'expired', 'disconnected', 'error')),
    granted_scopes TEXT[] NOT NULL DEFAULT '{}',
    provider_account_id TEXT,
    provider_account_label TEXT,
    connected_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    last_verified_at TIMESTAMPTZ,
    disconnected_at TIMESTAMPTZ,
    metadata JSONB NOT NULL DEFAULT '{}',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (user_id, provider_id)
);
CREATE TABLE IF NOT EXISTS integration_sync_states (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    connection_id UUID NOT NULL UNIQUE REFERENCES integration_connections(id) ON DELETE CASCADE,
    cursor JSONB NOT NULL DEFAULT '{}',
    watermark TIMESTAMPTZ,
    last_attempt_at TIMESTAMPTZ,
    last_success_at TIMESTAMPTZ,
    last_error TEXT,
    consecutive_failures INTEGER NOT NULL DEFAULT 0,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE TABLE IF NOT EXISTS integration_jobs (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    connection_id UUID NOT NULL REFERENCES integration_connections(id) ON DELETE CASCADE,
    job_type TEXT NOT NULL CHECK (job_type IN ('initial_backfill', 'incremental_sync', 'webhook_recovery', 'replay', 'export_import')),
    status TEXT NOT NULL DEFAULT 'queued'
        CHECK (status IN ('queued', 'leased', 'running', 'completed', 'failed', 'cancelled')),
    available_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    leased_until TIMESTAMPTZ,
    lease_owner TEXT,
    attempt_count INTEGER NOT NULL DEFAULT 0,
    max_attempts INTEGER NOT NULL DEFAULT 5,
    payload JSONB NOT NULL DEFAULT '{}',
    error_message TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE TABLE IF NOT EXISTS source_items (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    connection_id UUID NOT NULL REFERENCES integration_connections(id) ON DELETE CASCADE,
    latest_payload_id UUID,
    provider_object_type TEXT NOT NULL,
    provider_object_id TEXT NOT NULL,
    canonical_type TEXT NOT NULL,
    canonical_text TEXT,
    analysis_eligible BOOLEAN NOT NULL DEFAULT TRUE,
    normalized_data JSONB NOT NULL DEFAULT '{}',
    occurred_at TIMESTAMPTZ,
    provider_created_at TIMESTAMPTZ,
    provider_updated_at TIMESTAMPTZ,
    deleted_at TIMESTAMPTZ,
    normalizer_version TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (connection_id, provider_object_type, provider_object_id)
);
`;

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

/** Brain migration 100's `episode_feedback`, copied (BE.episode-feedback). Needs podcast_episodes and users. */
export const AGENT_FEEDBACK_TABLE_SQL = `
CREATE TABLE IF NOT EXISTS episode_feedback (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    episode_id UUID NOT NULL REFERENCES podcast_episodes(id) ON DELETE CASCADE,
    feedback_text TEXT NOT NULL,
    rating INTEGER CHECK (rating BETWEEN 1 AND 5),
    source TEXT DEFAULT 'manual' CHECK (source IN ('manual', 'voice', 'tap')),
    processed BOOLEAN DEFAULT false,
    metadata JSONB DEFAULT '{}',
    created_at TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_episode_feedback_user ON episode_feedback(user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_episode_feedback_episode ON episode_feedback(episode_id);
CREATE INDEX IF NOT EXISTS idx_episode_feedback_unprocessed ON episode_feedback(user_id, processed) WHERE processed = false;
`;

export async function createAgentFeedbackTable(db: PGlite): Promise<void> {
  await db.exec(AGENT_FEEDBACK_TABLE_SQL);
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
