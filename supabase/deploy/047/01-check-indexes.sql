-- ============================================================================
-- 047 step 1: which of the new indexes does this database already have?
--
-- READ-ONLY. One statement, one result (paste the whole file, press Run).
-- It reads Postgres's own catalogue only, never a table of ours, so it cannot
-- fail because a table or column is missing: that is reported in a row instead.
-- backend/tests/perf-indexes.test.ts runs this exact file on a real Postgres,
-- before and after the indexes are built.
--
-- What to do with each row's `status`:
--   present         nothing to do; skip that run in 02-indexes-one-per-run.sql
--   present as ...  the same index exists under another name; skip that run
--   missing         run that numbered block in 02-indexes-one-per-run.sql
--   BROKEN          a build was interrupted; run the DROP line shown, then the block
--   skip            the table or a column is not in this database; nothing to do
-- ============================================================================
WITH expected (run, index_name, table_name, needs_columns, definition) AS (
    VALUES
        (1, 'idx_raw_content_user_type_at', 'raw_content', 'user_id,content_type,content_date,created_at,id', 'public.raw_content USING btree (user_id, content_type, COALESCE(content_date, created_at) DESC, id DESC)'),
        (2, 'idx_raw_content_user_created', 'raw_content', 'user_id,created_at', 'public.raw_content USING btree (user_id, created_at DESC)'),
        (3, 'idx_conversation_turns_raw_content', 'conversation_turns', 'raw_content_id', 'public.conversation_turns USING btree (raw_content_id) WHERE (raw_content_id IS NOT NULL)'),
        (4, 'idx_integration_jobs_connection_status', 'integration_jobs', 'connection_id,status', 'public.integration_jobs USING btree (connection_id, status)'),
        (5, 'idx_integration_jobs_user_open', 'integration_jobs', 'user_id,status', 'public.integration_jobs USING btree (user_id) WHERE (status = ANY (ARRAY[''queued''::text, ''leased''::text, ''running''::text]))'),
        (6, 'idx_daily_briefs_audio_ready', 'daily_briefs', 'audio_updated_at,audio_status,kind', 'public.daily_briefs USING btree (audio_updated_at) WHERE ((audio_status = ''ready''::text) AND (kind = ''brief''::text))'),
        (7, 'idx_podcast_episodes_user_status_created', 'podcast_episodes', 'user_id,status,created_at', 'public.podcast_episodes USING btree (user_id, status, created_at DESC)'),
        (8, 'idx_raw_content_user_pending_new', 'raw_content', 'user_id,created_at,processing_status,next_attempt_at', 'public.raw_content USING btree (user_id, created_at) WHERE ((processing_status = ''pending''::text) AND (next_attempt_at IS NULL))'),
        (9, 'idx_raw_content_user_outstanding', 'raw_content', 'user_id,processing_status', 'public.raw_content USING btree (user_id) WHERE (processing_status = ANY (ARRAY[''pending''::text, ''processing''::text]))'),
        (10, 'idx_raw_content_user_type_created', 'raw_content', 'user_id,content_type,created_at', 'public.raw_content USING btree (user_id, content_type, created_at DESC)'),
        (11, 'idx_raw_content_onboarding_profile_created', 'raw_content', 'created_at,content_type', 'public.raw_content USING btree (created_at) WHERE (content_type = ''onboarding_profile''::text)'),
        (12, 'idx_raw_content_created_user', 'raw_content', 'created_at,user_id', 'public.raw_content USING btree (created_at) INCLUDE (user_id)'),
        (13, 'idx_assertions_user_origin_prefix', 'assertions', 'user_id,origin_key', 'public.assertions USING btree (user_id, origin_key text_pattern_ops)'),
        (14, 'idx_assertions_user_active_observed', 'assertions', 'user_id,observed_at,status,valid_to', 'public.assertions USING btree (user_id, observed_at DESC) WHERE ((status = ''active''::text) AND (valid_to IS NULL))'),
        (15, 'idx_question_answers_user', 'question_answers', 'user_id', 'public.question_answers USING btree (user_id)'),
        (16, 'idx_behavior_pattern_whys_user', 'behavior_pattern_whys', 'user_id', 'public.behavior_pattern_whys USING btree (user_id)'),
        (17, 'idx_raw_content_user_no_embedding', 'raw_content', 'user_id,created_at,embedding,content', 'public.raw_content USING btree (user_id, created_at DESC) WHERE ((embedding IS NULL) AND (content IS NOT NULL))'),
        (18, 'idx_reference_items_user_status_created', 'reference_items', 'user_id,status,created_at', 'public.reference_items USING btree (user_id, status, created_at DESC)'),
        (19, 'idx_goal_reads_user_checked', 'goal_reads', 'user_id,checked_at', 'public.goal_reads USING btree (user_id, checked_at DESC) WHERE (checked_at IS NOT NULL)'),
        (21, 'idx_raw_content_user_fts', 'raw_content', 'user_id,content', 'public.raw_content USING gin (user_id, to_tsvector(''english''::regconfig, COALESCE(content, ''''::text)))')
), looked AS (
    SELECT e.*,
           to_regclass('public.' || e.table_name) AS table_oid,
           (SELECT string_agg(col, ', ')
              FROM unnest(string_to_array(e.needs_columns, ',')) AS col
             WHERE NOT EXISTS (SELECT 1 FROM pg_attribute a
                                WHERE a.attrelid = to_regclass('public.' || e.table_name)
                                  AND a.attname = col AND a.attnum > 0 AND NOT a.attisdropped)) AS missing_columns,
           i.indexrelid, i.indisvalid, i.indisready
      FROM expected e
      LEFT JOIN pg_class c ON c.relname = e.index_name AND c.relkind = 'i'
                          AND c.relnamespace = (SELECT oid FROM pg_namespace WHERE nspname = 'public')
      LEFT JOIN pg_index i ON i.indexrelid = c.oid
)
SELECT l.run,
       l.index_name,
       l.table_name,
       CASE
           WHEN l.table_oid IS NULL THEN 'skip: table ' || l.table_name || ' is not in this database'
           WHEN l.indexrelid IS NOT NULL AND NOT (l.indisvalid AND l.indisready)
               THEN 'BROKEN: first run  DROP INDEX CONCURRENTLY IF EXISTS ' || l.index_name || '  on its own, then run ' || l.run
           WHEN l.indexrelid IS NOT NULL THEN 'present'
           WHEN l.missing_columns IS NOT NULL THEN 'skip: column ' || l.missing_columns || ' is not in this database'
           WHEN twin.name IS NOT NULL THEN 'present as ' || twin.name
           WHEN l.index_name = 'idx_raw_content_user_fts' AND NOT EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'btree_gin')
               THEN 'missing: run ' || (l.run - 1) || ', then run ' || l.run
           ELSE 'missing: run ' || l.run
       END AS status,
       CASE WHEN l.table_oid IS NOT NULL THEN pg_size_pretty(pg_table_size(l.table_oid)) END AS table_size,
       CASE WHEN l.table_oid IS NOT NULL THEN (SELECT GREATEST(reltuples, 0)::bigint FROM pg_class WHERE oid = l.table_oid) END AS rows_estimate,
       CASE WHEN l.indexrelid IS NOT NULL THEN pg_get_indexdef(l.indexrelid) END AS found_definition,
       (SELECT string_agg(ci.relname, ', ' ORDER BY ci.relname)
          FROM pg_index x JOIN pg_class ci ON ci.oid = x.indexrelid
         WHERE x.indrelid = l.table_oid) AS all_indexes_on_table
  FROM looked l
  LEFT JOIN LATERAL (
      SELECT ci.relname AS name
        FROM pg_index x JOIN pg_class ci ON ci.oid = x.indexrelid
       WHERE x.indrelid = l.table_oid AND x.indisvalid AND ci.relname <> l.index_name
         AND regexp_replace(pg_get_indexdef(x.indexrelid), '^CREATE (UNIQUE )?INDEX \S+ ON ', '') = l.definition
       ORDER BY ci.relname
       LIMIT 1
  ) twin ON TRUE
 ORDER BY l.run;
