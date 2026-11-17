-- ============================================================================
-- 047 step 3: the functions and the policies (PERF-AUDIT-1, batch P3)
--
-- Paste the whole file and press Run, AFTER the index runs of step 2.
-- It is migration 047 from its section 2 to the end, word for word, WITHOUT the
-- indexes: in production an index is only ever built by step 2's CONCURRENTLY
-- runs, never by a plain CREATE INDEX (that would stop writes to the table
-- while it builds). backend/tests/perf-indexes.test.ts fails if this file and
-- the migration differ, and runs it on a real Postgres after step 2.
--
-- What it changes: three functions are replaced by versions that give the same
-- answers and can use the new index; one small function is added; each policy
-- that calls auth.uid() per row is rewritten to call it once. No data changes.
-- Safe to run twice. Safe before or after the backend deploy.
-- One transaction: if any part fails, nothing is changed. It waits at most 5 s
-- for a table (the policy rewrite needs each table for an instant); if it says
-- "lock timeout", nothing happened: run it again a minute later.
-- ============================================================================
BEGIN;
SET LOCAL lock_timeout = '5s';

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

COMMIT;
