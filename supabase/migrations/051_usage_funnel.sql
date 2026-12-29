-- ============================================================================
-- 051: where people stop
--
-- Goal: Shaurya, 29 Dec: "Where they stop, where they start, what the problems
-- are." Two questions over usage_events (048), answered in the database so the
-- server never pages through every event:
--
--   usage_funnel(since)   of the people who joined since then, how many reached
--                         each step. A step counts once a person, and only when
--                         its door answered well (status 2xx).
--   usage_stops(since)    of those people, the last page each quiet person was
--                         on (no event for 3 days), counted by page.
--
-- Counts only: no ids and no words leave these functions.
-- People who joined before events were switched on would look as if they never
-- did the early steps, so both leave out anyone who joined before the first
-- event the server kept (a phone may send ones up to a week old).
--
-- Needs 048. Read only. service_role only.
-- Files only: never applied to production by an agent.
-- ============================================================================

CREATE OR REPLACE FUNCTION usage_funnel(p_since TIMESTAMPTZ)
RETURNS TABLE (step TEXT, people INTEGER)
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = public
AS $$
#variable_conflict use_column
DECLARE
    v_connected UUID[] := '{}';
BEGIN
    -- Google and the other sign-in sources finish in the browser, not at a door, so they leave no event: their row
    -- in the agent's integration_connections is what says they connected. That table is not made by this repo.
    IF to_regclass('public.integration_connections') IS NOT NULL THEN
        SELECT COALESCE(array_agg(DISTINCT c.user_id), '{}') INTO v_connected
          FROM integration_connections c JOIN users u ON u.id = c.user_id WHERE u.created_at >= p_since;
    END IF;
    RETURN QUERY
    WITH joined AS (
        SELECT u.id, u.created_at FROM users u
         WHERE u.created_at >= GREATEST(p_since, (SELECT MIN(occurred_at) FROM usage_events WHERE source = 'server'))
    ), did AS (
        SELECT e.user_id, e.name
          FROM usage_events e JOIN joined j ON j.id = e.user_id
         WHERE e.source = 'server' AND (e.properties->>'status') ~ '^2[0-9][0-9]$'
         GROUP BY 1, 2
    ), steps(pos, step, names) AS (VALUES
        (2, 'answered',  ARRAY['onboarding.answers.create', 'onboarding.reflect']),
        (3, 'connected', ARRAY['sources.connected', 'sources.batches']),
        (4, 'finished',  ARRAY['onboarding.complete']),
        (5, 'wrote',     ARRAY['entries.create', 'conversation.send', 'journal.send', 'threads.send'])
    )
    SELECT s.step, s.people FROM (
        SELECT 1 AS pos, 'joined' AS step, (SELECT COUNT(*) FROM joined)::int AS people
        UNION ALL
        SELECT st.pos, st.step, (SELECT COUNT(*) FROM joined j
            WHERE EXISTS (SELECT 1 FROM did d WHERE d.user_id = j.id AND d.name = ANY (st.names))
               OR (st.step = 'connected' AND j.id = ANY (v_connected)))::int FROM steps st
        UNION ALL
        SELECT 6, 'next_day', (SELECT COUNT(*) FROM joined j WHERE EXISTS (
            SELECT 1 FROM usage_events e WHERE e.user_id = j.id AND e.occurred_at >= j.created_at + INTERVAL '1 day'))::int
        UNION ALL
        SELECT 7, 'next_week', (SELECT COUNT(*) FROM joined j WHERE EXISTS (
            SELECT 1 FROM usage_events e WHERE e.user_id = j.id AND e.occurred_at >= j.created_at + INTERVAL '7 days'))::int
    ) s ORDER BY s.pos;
END $$;

CREATE OR REPLACE FUNCTION usage_stops(p_since TIMESTAMPTZ, p_now TIMESTAMPTZ DEFAULT NOW())
RETURNS TABLE (screen TEXT, people INTEGER)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = public
AS $$
    WITH joined AS (
        SELECT u.id FROM users u
         WHERE u.created_at >= GREATEST(p_since, (SELECT MIN(occurred_at) FROM usage_events WHERE source = 'server'))
    ), quiet AS (
        SELECT j.id FROM joined j
         WHERE NOT EXISTS (SELECT 1 FROM usage_events e WHERE e.user_id = j.id AND e.occurred_at > p_now - INTERVAL '3 days')
    ), last_page AS (
        SELECT q.id, (SELECT e.properties->>'screen' FROM usage_events e
                       WHERE e.user_id = q.id AND e.kind = 'screen' ORDER BY e.occurred_at DESC LIMIT 1) AS screen
          FROM quiet q
    )
    SELECT COALESCE(l.screen, 'unknown'), COUNT(*)::int FROM last_page l GROUP BY 1 ORDER BY 2 DESC, 1;
$$;

REVOKE ALL ON FUNCTION usage_funnel(TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION usage_stops(TIMESTAMPTZ, TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION usage_funnel(TIMESTAMPTZ) TO service_role;
GRANT EXECUTE ON FUNCTION usage_stops(TIMESTAMPTZ, TIMESTAMPTZ) TO service_role;
