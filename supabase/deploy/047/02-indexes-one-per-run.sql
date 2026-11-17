-- ============================================================================
-- 047 step 2: the indexes, built without blocking writes (PERF-AUDIT-1, batch P3)
--
-- HOW TO RUN (Supabase SQL editor)
--   * ONE statement per run. Select one "RUN n" block (the single CREATE line),
--     press Run, wait for "Success", then the next. Never run the whole file at
--     once: CREATE INDEX CONCURRENTLY refuses to run together with anything else
--     ("cannot run inside a transaction block").
--   * First paste 01-check-indexes.sql. Only run the blocks it marks "missing".
--   * Every statement is IF NOT EXISTS: running one twice does nothing.
--   * If a run is interrupted or times out, the index is left half-built and
--     01-check-indexes.sql shows it as BROKEN with the exact line to remove it.
--   * If a table or column is not in this database the run fails with
--     "does not exist": that index is not needed yet, go on to the next.
--   * Nothing here deletes or changes data. To undo one: DROP INDEX CONCURRENTLY IF EXISTS <name>;
--
-- The same list, without CONCURRENTLY, is supabase/migrations/047_perf_indexes.sql
-- (backend/tests/perf-indexes.test.ts fails if the two differ, and runs every
-- line below, one at a time, on a real Postgres).
-- ============================================================================

-- RUN 1 of 21  (IX-A)  B1: entries_today / entries_list / threads_list's older-entries branch
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_raw_content_user_type_at ON raw_content (user_id, content_type, (COALESCE(content_date, created_at)) DESC, id DESC);

-- RUN 2 of 21  (IX-F)  B7: "newest rows of one person" (podcasts/store.ts firstEpisode; not in the audit's list, added with B7)
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_raw_content_user_created ON raw_content (user_id, created_at DESC);

-- RUN 3 of 21  (IX-B)  B2: conversation_turns.raw_content_id (FK ON DELETE SET NULL) and threads/store.ts's reply lookup
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_conversation_turns_raw_content ON conversation_turns (raw_content_id) WHERE raw_content_id IS NOT NULL;

-- RUN 4 of 21  (IX3)  C1 dead-letter scan, B8 sources embed, FK cascade from integration_connections
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_integration_jobs_connection_status ON integration_jobs (connection_id, status);

-- RUN 5 of 21  (IX4)  brain onboarding/pipeline.ts (the existing partial index leaves out 'running')
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_integration_jobs_user_open ON integration_jobs (user_id) WHERE status IN ('queued', 'leased', 'running');

-- RUN 6 of 21  (IX-D)  B9: push_discover's brief branch (046), once a minute
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_daily_briefs_audio_ready ON daily_briefs (audio_updated_at) WHERE audio_status = 'ready' AND kind = 'brief';

-- RUN 7 of 21  (IX-E)  podcasts library and firstEpisode; brain podcast.ts, routes/notifications.ts
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_podcast_episodes_user_status_created ON podcast_episodes (user_id, status, created_at DESC);

-- RUN 8 of 21  (IX1)  brain claim-work.ts
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_raw_content_user_pending_new ON raw_content (user_id, created_at) WHERE processing_status = 'pending' AND next_attempt_at IS NULL;

-- RUN 9 of 21  (IX2)  brain onboarding/pipeline.ts
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_raw_content_user_outstanding ON raw_content (user_id) WHERE processing_status IN ('pending', 'processing');

-- RUN 10 of 21  (IX5)  brain onboarding/pipeline.ts, podcast.ts, reference/capture.ts; backend onboarding/store.ts
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_raw_content_user_type_created ON raw_content (user_id, content_type, created_at DESC);

-- RUN 11 of 21  (IX6)  C2: brain onboarding-pipeline.ts (a scan of everyone, every minute)
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_raw_content_onboarding_profile_created ON raw_content (created_at) WHERE content_type = 'onboarding_profile';

-- RUN 12 of 21  (IX7)  C2: brain daily-ingestion.ts, weekly-podcast.ts
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_raw_content_created_user ON raw_content (created_at) INCLUDE (user_id);

-- RUN 13 of 21  (IX8)  C13: brain/lease.ts (LIKE 'journal:<id>:%')
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_assertions_user_origin_prefix ON assertions (user_id, origin_key text_pattern_ops);

-- RUN 14 of 21  (IX9)  C14: brain run-promoter.ts; search_person's facts
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_assertions_user_active_observed ON assertions (user_id, observed_at DESC) WHERE status = 'active' AND valid_to IS NULL;

-- RUN 15 of 21  (IX10)  brain onboarding/pipeline.ts (a count with no status filter)
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_question_answers_user ON question_answers (user_id);

-- RUN 16 of 21  (IX11)  brain understanding/read.ts
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_behavior_pattern_whys_user ON behavior_pattern_whys (user_id);

-- RUN 17 of 21  (IX12)  brain batch-outputs.ts (embedMissing)
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_raw_content_user_no_embedding ON raw_content (user_id, created_at DESC) WHERE embedding IS NULL AND content IS NOT NULL;

-- RUN 18 of 21  (IX14)  brain reference/enrich.ts, embed.ts, relevance.ts
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_reference_items_user_status_created ON reference_items (user_id, status, created_at DESC);

-- RUN 19 of 21  (IX15)  goals/store.ts (only (user_id, read_at) exists, brain 158)
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_goal_reads_user_checked ON goal_reads (user_id, checked_at DESC) WHERE checked_at IS NOT NULL;

-- RUN 20 of 21  (C8)  needed by run 21; a small extension, no data touched
CREATE EXTENSION IF NOT EXISTS btree_gin WITH SCHEMA extensions;

-- RUN 21 of 21  (C8)  search_person keyword half: one person's rows only (needs run 20 first; the largest build here)
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_raw_content_user_fts ON raw_content USING gin (user_id, to_tsvector('english', coalesce(content, '')));

-- NOT a step (C21). idx_daily_briefs_user_date repeats the table's own UNIQUE (user_id, brief_date)
-- index, so it only costs writes. It is the brain's index (its migration 128 would make it again),
-- so it is left alone here. Only if the brain's owner agrees, and never as part of this deploy:
--   -- DROP INDEX CONCURRENTLY IF EXISTS idx_daily_briefs_user_date;
