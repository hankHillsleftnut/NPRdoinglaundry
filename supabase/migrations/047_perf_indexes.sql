-- ============================================================================
-- 047: indexes and index-friendly reads (performance audit part 1, F335;
--      PERF-AUDIT-1.md batch P3: B1, B2, B8, B9, C8's index half, C20, C21
--      and the audit's "Index SQL" list)
--
-- What this does, in order:
--   1. Indexes. Every one is IF NOT EXISTS, so a database that already has it
--      (made by hand, or by the production steps below) is left alone. Several
--      are on the brain's tables (retrospect-agent migrations 1xx), which a
--      database built from this repo alone does not have: each index is tried
--      on its own and skipped with a NOTICE when its table or column is not
--      there, the way 046's push_discover reads daily_briefs.
--   2. entries_today, entries_list, threads_list: the same answers, written so
--      the new index can bound the read (B1). The old tests stay in place as
--      the exact check; a range the index can use is added in front of them.
--   3. sources_with_data: one read in place of one probe per connection (B8).
--   4. Row-level-security policies call auth.uid() once per statement, not
--      once per row (C20).
--
-- PRODUCTION: do not run this file first. A plain CREATE INDEX holds a lock
-- that stops writes to the table for as long as the build takes. Use the
-- steps in supabase/deploy/047/ (copied to pipeline/deploy/W8-16nov/p3/):
-- 01 the read-only check, 02 one CREATE INDEX CONCURRENTLY per run, 03 this
-- file from section 2 on (no index is built by it). On a fresh or staging
-- database this file alone is enough.
--
-- NOT in here on purpose:
--   * C21: idx_daily_briefs_user_date duplicates UNIQUE (user_id, brief_date).
--     Dropping an index is not undone by a paste, and the brain's migration 128
--     recreates it, so the drop is left to the brain's repo. If wanted:
--       -- DROP INDEX CONCURRENTLY IF EXISTS idx_daily_briefs_user_date;
--   * C8's other half: raw_content.embedding is vector(3072), which pgvector
--     cannot index (2,000 dimensions at most). That needs re-embedding or a
--     halfvec cast in the brain's search_person, a brain change.
--
-- To undo: DROP INDEX IF EXISTS <name> for any index below; re-run 023 and 041's
-- three function bodies; DROP FUNCTION IF EXISTS sources_with_data(UUID).
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. Indexes (the same list, with CONCURRENTLY, is supabase/deploy/047/02;
--    backend/tests/perf-indexes.test.ts fails if the two lists differ)
-- ---------------------------------------------------------------------------
DO $perf$
DECLARE
    v_sql TEXT;
BEGIN
    FOREACH v_sql IN ARRAY ARRAY[
        -- IX-A  B1: entries_today / entries_list / threads_list's older-entries branch
        $ix$CREATE INDEX IF NOT EXISTS idx_raw_content_user_type_at ON raw_content (user_id, content_type, (COALESCE(content_date, created_at)) DESC, id DESC)$ix$,
        -- IX-F  B7: "newest rows of one person" (podcasts/store.ts firstEpisode; not in the audit's list, added with B7)
        $ix$CREATE INDEX IF NOT EXISTS idx_raw_content_user_created ON raw_content (user_id, created_at DESC)$ix$,
        -- IX-B  B2: conversation_turns.raw_content_id (FK ON DELETE SET NULL) and threads/store.ts's reply lookup
        $ix$CREATE INDEX IF NOT EXISTS idx_conversation_turns_raw_content ON conversation_turns (raw_content_id) WHERE raw_content_id IS NOT NULL$ix$,
        -- IX3   C1 dead-letter scan, B8 sources embed, FK cascade from integration_connections
        $ix$CREATE INDEX IF NOT EXISTS idx_integration_jobs_connection_status ON integration_jobs (connection_id, status)$ix$,
        -- IX4   brain onboarding/pipeline.ts (the existing partial index leaves out 'running')
        $ix$CREATE INDEX IF NOT EXISTS idx_integration_jobs_user_open ON integration_jobs (user_id) WHERE status IN ('queued', 'leased', 'running')$ix$,
        -- IX-D  B9: push_discover's brief branch (046), once a minute
        $ix$CREATE INDEX IF NOT EXISTS idx_daily_briefs_audio_ready ON daily_briefs (audio_updated_at) WHERE audio_status = 'ready' AND kind = 'brief'$ix$,
        -- IX-E  podcasts library and firstEpisode; brain podcast.ts, routes/notifications.ts
        $ix$CREATE INDEX IF NOT EXISTS idx_podcast_episodes_user_status_created ON podcast_episodes (user_id, status, created_at DESC)$ix$,
        -- IX1   brain claim-work.ts
        $ix$CREATE INDEX IF NOT EXISTS idx_raw_content_user_pending_new ON raw_content (user_id, created_at) WHERE processing_status = 'pending' AND next_attempt_at IS NULL$ix$,
        -- IX2   brain onboarding/pipeline.ts
        $ix$CREATE INDEX IF NOT EXISTS idx_raw_content_user_outstanding ON raw_content (user_id) WHERE processing_status IN ('pending', 'processing')$ix$,
        -- IX5   brain onboarding/pipeline.ts, podcast.ts, reference/capture.ts; backend onboarding/store.ts
        $ix$CREATE INDEX IF NOT EXISTS idx_raw_content_user_type_created ON raw_content (user_id, content_type, created_at DESC)$ix$,
        -- IX6   C2: brain onboarding-pipeline.ts (a scan of everyone, every minute)
        $ix$CREATE INDEX IF NOT EXISTS idx_raw_content_onboarding_profile_created ON raw_content (created_at) WHERE content_type = 'onboarding_profile'$ix$,
        -- IX7   C2: brain daily-ingestion.ts, weekly-podcast.ts
        $ix$CREATE INDEX IF NOT EXISTS idx_raw_content_created_user ON raw_content (created_at) INCLUDE (user_id)$ix$,
        -- IX8   C13: brain/lease.ts (LIKE 'journal:<id>:%')
        $ix$CREATE INDEX IF NOT EXISTS idx_assertions_user_origin_prefix ON assertions (user_id, origin_key text_pattern_ops)$ix$,
        -- IX9   C14: brain run-promoter.ts; search_person's facts
        $ix$CREATE INDEX IF NOT EXISTS idx_assertions_user_active_observed ON assertions (user_id, observed_at DESC) WHERE status = 'active' AND valid_to IS NULL$ix$,
        -- IX10  brain onboarding/pipeline.ts (a count with no status filter)
        $ix$CREATE INDEX IF NOT EXISTS idx_question_answers_user ON question_answers (user_id)$ix$,
        -- IX11  brain understanding/read.ts
        $ix$CREATE INDEX IF NOT EXISTS idx_behavior_pattern_whys_user ON behavior_pattern_whys (user_id)$ix$,
        -- IX12  brain batch-outputs.ts (embedMissing)
        $ix$CREATE INDEX IF NOT EXISTS idx_raw_content_user_no_embedding ON raw_content (user_id, created_at DESC) WHERE embedding IS NULL AND content IS NOT NULL$ix$,
        -- IX14  brain reference/enrich.ts, embed.ts, relevance.ts
        $ix$CREATE INDEX IF NOT EXISTS idx_reference_items_user_status_created ON reference_items (user_id, status, created_at DESC)$ix$,
        -- IX15  goals/store.ts (only (user_id, read_at) exists, brain 158)
        $ix$CREATE INDEX IF NOT EXISTS idx_goal_reads_user_checked ON goal_reads (user_id, checked_at DESC) WHERE checked_at IS NOT NULL$ix$
    ] LOOP
        BEGIN
            EXECUTE v_sql;
        EXCEPTION WHEN undefined_table OR undefined_column THEN
            RAISE NOTICE '047: skipped, not in this database yet (%): %', SQLERRM, v_sql;
        END;
    END LOOP;
END
$perf$;

-- C8, the keyword half: search_person's kw_items asks for one person's rows that match the words.
-- idx_raw_content_fts (brain 145) is keyed by the words alone, so it finds everyone's matching rows
-- and the person is filtered afterwards. With btree_gin the person can be the index's first key, and
-- the same query, unchanged, reads only that person's rows. Skipped where btree_gin cannot be installed.
DO $perf$
BEGIN
    BEGIN
        IF EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'extensions') THEN
            CREATE EXTENSION IF NOT EXISTS btree_gin WITH SCHEMA extensions;
        ELSE
            CREATE EXTENSION IF NOT EXISTS btree_gin;
        END IF;
        CREATE INDEX IF NOT EXISTS idx_raw_content_user_fts ON raw_content USING gin (user_id, to_tsvector('english', coalesce(content, '')));
    EXCEPTION WHEN undefined_file OR feature_not_supported OR insufficient_privilege OR undefined_object THEN
        RAISE NOTICE '047: skipped idx_raw_content_user_fts (btree_gin is not available here): %', SQLERRM;
    END;
END
$perf$;

-- ---------------------------------------------------------------------------
-- 2. The journal's reads, bounded by IX-A (B1)
--
-- Before: `(moment AT TIME ZONE zone)::date = day` and a cursor test on a number
-- computed from the moment. Neither can use an index on the moment, so every
-- journal open read all of the person's rows, Gmail and Docs included.
-- Now: a plain range on the moment goes first (the index can serve it), and
-- the original test stays behind it unchanged, so the answer is the same row
-- for row. The range is deliberately wider than the day (a day either side,
-- which covers every daylight-saving shift) and wider than the cursor (1 ms).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION entries_today(p_user UUID, p_types TEXT[], p_zone TEXT, p_now TIMESTAMPTZ, p_limit INT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_zone TEXT;
    v_day DATE;
    v_from TIMESTAMPTZ;
    v_entries JSONB;
BEGIN
    v_zone := resolve_zone(p_user, p_zone);
    IF v_zone IS NULL THEN
        RETURN jsonb_build_object('outcome', 'no_user');
    END IF;
    v_day := (p_now AT TIME ZONE v_zone)::date;
    v_from := v_day::timestamp AT TIME ZONE v_zone;
    SELECT COALESCE(jsonb_agg(entry_fields_json(r.id, r.content_type, r.content, r.content_date, r.created_at, r.processing_status, r.metadata, v_zone)
                              ORDER BY COALESCE(r.content_date, r.created_at), r.id), '[]'::jsonb)
      INTO v_entries
      FROM (
          SELECT id, content_type, content, content_date, created_at, processing_status, metadata FROM raw_content
           WHERE user_id = p_user AND content_type = ANY(p_types)
             AND COALESCE(content_date, created_at) >= v_from - INTERVAL '1 day'
             AND COALESCE(content_date, created_at) < v_from + INTERVAL '2 days'
             AND (COALESCE(content_date, created_at) AT TIME ZONE v_zone)::date = v_day
           ORDER BY COALESCE(content_date, created_at) DESC, id DESC
           LIMIT p_limit
      ) r;
    RETURN jsonb_build_object('date', v_day, 'entries', v_entries);
END;
$$;

CREATE OR REPLACE FUNCTION entries_list(
    p_user UUID, p_types TEXT[], p_zone TEXT, p_limit INT, p_before_us BIGINT, p_before_id UUID, p_pattern TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_zone TEXT;
    -- The cursor's moment plus 1 ms, or no bound at all for the first page.
    v_before TIMESTAMPTZ := COALESCE('epoch'::timestamptz + p_before_us * INTERVAL '1 microsecond' + INTERVAL '1 millisecond', 'infinity'::timestamptz);
    v_entries JSONB;
BEGIN
    v_zone := resolve_zone(p_user, p_zone);
    IF v_zone IS NULL THEN
        RETURN jsonb_build_object('outcome', 'no_user');
    END IF;
    SELECT COALESCE(jsonb_agg(entry_fields_json(r.id, r.content_type, r.content, r.content_date, r.created_at, r.processing_status, r.metadata, v_zone)
                              ORDER BY r.at DESC, r.id DESC), '[]'::jsonb)
      INTO v_entries
      FROM (
          SELECT id, content_type, content, content_date, created_at, processing_status, metadata,
                 COALESCE(content_date, created_at) AS at
            FROM raw_content
           WHERE user_id = p_user AND content_type = ANY(p_types)
             AND COALESCE(content_date, created_at) <= v_before
             AND (p_before_us IS NULL
                  OR ((extract(epoch FROM COALESCE(content_date, created_at)) * 1000000)::bigint, id) < (p_before_us, p_before_id))
             AND (p_pattern IS NULL OR content ILIKE p_pattern ESCAPE '\')
           ORDER BY COALESCE(content_date, created_at) DESC, id DESC
           LIMIT p_limit
      ) r;
    RETURN jsonb_build_object('entries', v_entries);
END;
$$;

CREATE OR REPLACE FUNCTION threads_list(p_user UUID, p_types TEXT[], p_zone TEXT, p_limit INT, p_before_us BIGINT, p_before_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_zone TEXT;
    -- The cursor's moment plus 1 ms, or no bound at all for the first page (as entries_list).
    v_before TIMESTAMPTZ := COALESCE('epoch'::timestamptz + p_before_us * INTERVAL '1 microsecond' + INTERVAL '1 millisecond', 'infinity'::timestamptz);
    v_threads JSONB;
BEGIN
    v_zone := resolve_zone(p_user, p_zone);
    IF v_zone IS NULL THEN
        RETURN jsonb_build_object('outcome', 'no_user');
    END IF;
    -- Each branch applies the cursor and the page size itself (review L5), so a page reads at most
    -- p_limit threads and p_limit older entries, never the person's whole history; counts and
    -- previews are computed for the page only.
    WITH real AS (
        SELECT t.id, t.title, t.title_source, t.origin, FALSE AS legacy, t.last_activity_at AS at,
               t.break_reason, t.broke_at, NULL::bigint AS messages, NULL::text AS preview
          FROM journal_threads t
         WHERE t.user_id = p_user AND t.state = 'active'
           AND EXISTS (SELECT 1 FROM journal_messages m WHERE m.thread_id = t.id)
           AND t.last_activity_at <= v_before
           AND (p_before_us IS NULL OR ((EXTRACT(EPOCH FROM t.last_activity_at) * 1000000)::bigint, t.id) < (p_before_us, p_before_id))
         ORDER BY t.last_activity_at DESC, t.id DESC
         LIMIT p_limit
    ), legacy AS (
        SELECT r.id, NULL::text AS title, NULL::text AS title_source, 'legacy'::text AS origin, TRUE AS legacy,
               COALESCE(r.content_date, r.created_at) AS at,
               'legacy'::text AS break_reason, COALESCE(r.content_date, r.created_at) AS broke_at,
               1::bigint AS messages, left(r.content, 160) AS preview
          FROM raw_content r
         WHERE r.user_id = p_user AND r.content_type = ANY(p_types)
           AND COALESCE(r.content_date, r.created_at) <= v_before
           AND (p_before_us IS NULL OR ((EXTRACT(EPOCH FROM COALESCE(r.content_date, r.created_at)) * 1000000)::bigint, r.id) < (p_before_us, p_before_id))
           AND NOT EXISTS (SELECT 1 FROM journal_messages m WHERE m.raw_content_id = r.id)
           AND NOT (r.content_type = 'conversation' AND r.metadata->>'client_entry_id' IS NULL AND EXISTS (
                   SELECT 1 FROM raw_content k
                    WHERE k.user_id = p_user AND k.id <> r.id AND k.metadata->>'client_entry_id' IS NOT NULL
                      AND k.content = r.content
                      AND k.created_at BETWEEN r.created_at - INTERVAL '10 minutes' AND r.created_at + INTERVAL '10 minutes'))
         ORDER BY COALESCE(r.content_date, r.created_at) DESC, r.id DESC
         LIMIT p_limit
    ), top AS (
        SELECT x.* FROM (SELECT * FROM real UNION ALL SELECT * FROM legacy) x
         ORDER BY x.at DESC, x.id DESC
         LIMIT p_limit
    ), page AS (
        SELECT x.id, x.title, x.title_source, x.origin, x.legacy, x.at, x.break_reason, x.broke_at,
               CASE WHEN x.legacy THEN x.messages ELSE (SELECT count(*) FROM journal_messages m WHERE m.thread_id = x.id) END AS messages,
               CASE WHEN x.legacy THEN x.preview ELSE (SELECT left(r.content, 160) FROM journal_messages m JOIN raw_content r ON r.id = m.raw_content_id
                                                        WHERE m.thread_id = x.id AND m.role = 'person' ORDER BY m.position LIMIT 1) END AS preview,
               (EXTRACT(EPOCH FROM x.at) * 1000000)::bigint AS at_us
          FROM top x
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', p.id, 'title', p.title, 'title_source', p.title_source, 'origin', p.origin, 'legacy', p.legacy,
               'at', p.at, 'at_us', p.at_us, 'messages', p.messages, 'preview', p.preview,
               'break_reason', p.break_reason, 'broke_at', p.broke_at)
               ORDER BY p.at DESC, p.id DESC), '[]'::jsonb)
      INTO v_threads FROM page p;
    RETURN jsonb_build_object('threads', v_threads);
END;
$$;

-- ---------------------------------------------------------------------------
-- 3. Which of a person's connections hold any data (B8)
--
-- GET /v2/sources asked source_items once per connection (up to 19 requests).
-- This answers all of them in one: the ids of the person's connections that
-- have at least one item not deleted. The tables are the brain's (106); in a
-- database without them the answer is NULL and the store probes the old way.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION sources_with_data(p_user UUID)
RETURNS JSONB
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_ids JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(c.id), '[]'::jsonb) INTO v_ids
      FROM integration_connections c
     WHERE c.user_id = p_user
       AND EXISTS (SELECT 1 FROM source_items s
                    WHERE s.connection_id = c.id AND s.user_id = p_user AND s.deleted_at IS NULL);
    RETURN v_ids;
EXCEPTION WHEN undefined_table OR undefined_column THEN
    RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION entries_today(UUID, TEXT[], TEXT, TIMESTAMPTZ, INT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION entries_list(UUID, TEXT[], TEXT, INT, BIGINT, UUID, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION threads_list(UUID, TEXT[], TEXT, INT, BIGINT, UUID) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION sources_with_data(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION entries_today(UUID, TEXT[], TEXT, TIMESTAMPTZ, INT) TO service_role;
GRANT EXECUTE ON FUNCTION entries_list(UUID, TEXT[], TEXT, INT, BIGINT, UUID, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION threads_list(UUID, TEXT[], TEXT, INT, BIGINT, UUID) TO service_role;
GRANT EXECUTE ON FUNCTION sources_with_data(UUID) TO service_role;

-- ---------------------------------------------------------------------------
-- 4. Policies ask who is signed in once per statement (C20)
--
-- `user_id = auth.uid()` calls auth.uid() for every row it looks at;
-- `user_id = (SELECT auth.uid())` calls it once and reuses the answer (the
-- form Supabase's own advisor asks for). Who may see what does not change.
-- Rather than list the brain's policies by name (production may hold others),
-- every policy in `public` that still has a bare auth.uid() is rewritten in
-- place from its own stored text. A policy already in the new form is left
-- alone, so this can be run any number of times.
-- ---------------------------------------------------------------------------
DO $rls$
DECLARE
    p RECORD;
    v_using TEXT;
    v_check TEXT;
BEGIN
    FOR p IN
        SELECT schemaname, tablename, policyname, qual, with_check
          FROM pg_policies
         WHERE schemaname = 'public'
           AND (qual ~ 'auth\.uid\(\)' OR with_check ~ 'auth\.uid\(\)')
    LOOP
        v_using := regexp_replace(p.qual, '(?<!SELECT )auth\.uid\(\)', '(SELECT auth.uid())', 'g');
        v_check := regexp_replace(p.with_check, '(?<!SELECT )auth\.uid\(\)', '(SELECT auth.uid())', 'g');
        IF v_using IS NOT DISTINCT FROM p.qual AND v_check IS NOT DISTINCT FROM p.with_check THEN
            CONTINUE;
        END IF;
        EXECUTE format('ALTER POLICY %I ON %I.%I', p.policyname, p.schemaname, p.tablename)
             || COALESCE(' USING (' || v_using || ')', '')
             || COALESCE(' WITH CHECK (' || v_check || ')', '');
    END LOOP;
END
$rls$;
