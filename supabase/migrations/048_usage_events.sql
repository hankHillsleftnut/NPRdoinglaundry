-- ============================================================================
-- 048: usage events -- number to be confirmed by the integrator
--
-- Goal: see how testers use the app (founder, 6 Dec: "how is this being used
-- between the 30, 40 people testing it?"), per person and in total, for the
-- tester dashboard (plan: thread "Plan one dashboard for testers and usage").
--
-- Why our own table: the founder chose an event log in our own database over
-- PostHog, TelemetryDeck, Aptabase, RudderStack and Segment (6 Dec research):
-- the privacy-first tools can't show one person's path, and the others would
-- put a second company between testers and us.
--
--   usage_events  one row per event, in the shape most event tools share:
--                 kind identify | screen | track, a name, a few properties.
--                 source 'server' rows mirror the door log (utils/log.ts):
--                 door name, status, error code, timings, cost, counts.
--                 source 'app' rows (a later change) carry the app's
--                 recorder events: screen ids, control ids, never text.
-- Content-free by construction: the server side copies only the door log's
-- checked fields; properties is capped at 2 KB per row.
-- Kept 90 days (purge_usage_events, called by the backend daily). Rows cascade
-- with the user; delete-my-data (DELETE /v2/account/data, not built yet) must
-- delete them too (contract 06 section 8).
--
-- Additive. RLS on; nothing for anon/authenticated; service_role only.
-- Files only: never applied to production by an agent.
-- ============================================================================

CREATE TABLE IF NOT EXISTS usage_events (
    id           BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id      UUID REFERENCES users(id) ON DELETE CASCADE,   -- null on public doors (sign-in, waitlist)
    source       TEXT NOT NULL CHECK (source IN ('server', 'app')),
    kind         TEXT NOT NULL CHECK (kind IN ('identify', 'screen', 'track')),
    name         TEXT NOT NULL CHECK (name ~ '^[a-z][a-z0-9._-]{0,63}$'),
    properties   JSONB NOT NULL DEFAULT '{}' CHECK (pg_column_size(properties) <= 2048),
    app_version  TEXT,
    session_id   UUID,                                          -- app events (later); null for server rows
    occurred_at  TIMESTAMPTZ NOT NULL,
    received_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_usage_events_user_time ON usage_events(user_id, occurred_at DESC);
CREATE INDEX IF NOT EXISTS idx_usage_events_name_time ON usage_events(name, occurred_at DESC);
CREATE INDEX IF NOT EXISTS idx_usage_events_time ON usage_events(occurred_at);

ALTER TABLE usage_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON usage_events FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, DELETE ON usage_events TO service_role;

-- Deletes events older than the cutoff, at most `batch` rows a call; returns how many went.
CREATE OR REPLACE FUNCTION purge_usage_events(cutoff TIMESTAMPTZ, batch INTEGER DEFAULT 50000)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
    removed INTEGER;
BEGIN
    DELETE FROM usage_events
     WHERE id IN (SELECT id FROM usage_events WHERE occurred_at < cutoff ORDER BY occurred_at LIMIT batch);
    GET DIAGNOSTICS removed = ROW_COUNT;
    RETURN removed;
END;
$$;
REVOKE ALL ON FUNCTION purge_usage_events(TIMESTAMPTZ, INTEGER) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION purge_usage_events(TIMESTAMPTZ, INTEGER) TO service_role;
