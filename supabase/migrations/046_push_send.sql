-- ============================================================================
-- 046: the "it's ready" push (N.push-send; change 52, F157, F342, F361)
--      (written as 043 on its own branch; 040 to 045 were taken by the time
--      it was merged, so it is 046. It was never applied anywhere as 043.)
--
-- Goal: when a person's episode or brief is ready, the backend sends ONE push
-- with a short written teaser, by day only, at most one a day, and never when
-- the person turned that kind off (contract 07 §5).
--
-- What this adds:
--   notification_preferences   one row per person who changed a switch; no row
--                              means every kind is on (the system's own
--                              permission prompt is the real opt-in)
--   notification_log           one row per episode or brief that became ready
--                              for a person who has a phone registered: the
--                              words, when they may go, what happened
--   and the functions the sender and the doors use, each one statement or one
--   small transaction, service_role only.
--
-- Why it is shaped this way:
--   * ONE push per episode or brief: UNIQUE (kind, ref_id). A second row for
--     the same thing cannot exist, whatever the sender does.
--   * AT MOST ONE A DAY, in the database and not only in code: a partial
--     unique index on (user_id, local_day) over the rows that are being sent
--     or were sent. push_claim is the only way a row gets its day, and a
--     second claim for the same person and day fails there.
--   * NEVER SENT TWICE: a row is claimed (queued -> sending) before Apple is
--     called. A send whose outcome is not known (the server died mid-send, or
--     the request was written and no answer came) ends `failed` with reason
--     `interrupted`: never queued again, and it KEEPS its day, because it may
--     have arrived. Only an answer from Apple that says "not delivered" puts a
--     row back (push_release).
--   * OFF MEANS OFF AT THE LAST MOMENT: push_claim re-reads the person's switch
--     in the same statement that takes the row.
--   * THE WORDS ARE THE PERSON'S: title and body sit in a table with RLS on,
--     no policies and every grant revoked; rows go with the account
--     (ON DELETE CASCADE); the words are blanked the moment a row is sent,
--     failed or dropped, and the row itself is deleted after 30 days.
--     `reason` is a closed list of codes, never text.
--   * A dead phone's token is removed by (token, environment) only, the same
--     key the table has, so one environment's answer never touches the other.
--
-- Reads podcast_episodes (004) and, when it is there in full, the brain's
-- daily_briefs (brain migration 128 for the table, 155 for its audio columns).
-- A database without daily_briefs, or with the table and not yet 155's
-- audio_status / audio_updated_at / audio_duration_seconds, simply has no
-- brief pushes: push_discover answers the episodes alone (review of PR #412,
-- B1: a missing brief column must never stop an episode's push).
--
-- The first episode (F361): the founder's rule is "as soon as it's ready, it
-- should be pushed". push_discover and push_due say which rows are a person's
-- first episode (podcast_episodes.generation_type = 'first', migration 029);
-- the sender sends those at once, at night too, and claims them with NO day
-- (push_claim's p_day NULL), so they neither use nor wait for the day's one
-- push: the unique index never sees a NULL day. Every other push keeps the
-- rules above.
--
-- Additive: two new tables, new functions, nothing existing is changed.
-- Safe to run again: IF NOT EXISTS and CREATE OR REPLACE throughout.
-- Files only: never applied to production by an agent.
-- ============================================================================

CREATE TABLE IF NOT EXISTS notification_preferences (
    user_id       UUID        PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    brief_ready   BOOLEAN     NOT NULL DEFAULT true,
    episode_ready BOOLEAN     NOT NULL DEFAULT true,
    questions     BOOLEAN     NOT NULL DEFAULT true,
    check_ins     BOOLEAN     NOT NULL DEFAULT true,
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS notification_log (
    id         UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id    UUID        NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    kind       TEXT        NOT NULL CHECK (kind IN ('episodeReady', 'briefReady')),
    ref_id     UUID        NOT NULL,
    title      TEXT        NOT NULL DEFAULT '',
    body       TEXT        NOT NULL DEFAULT '',
    words      TEXT        NOT NULL DEFAULT 'none' CHECK (words IN ('model', 'plain', 'none')),
    status     TEXT        NOT NULL CHECK (status IN ('queued', 'sending', 'sent', 'dropped', 'failed')),
    reason     TEXT        CHECK (reason IN ('off', 'no_zone', 'stale', 'one_a_day', 'no_device', 'apns_config', 'apns_auth', 'apns_retry', 'interrupted')),
    not_before TIMESTAMPTZ NOT NULL DEFAULT now(),
    expires_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    local_day  DATE,
    claimed_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    sent_at    TIMESTAMPTZ,
    UNIQUE (kind, ref_id)
);

CREATE INDEX IF NOT EXISTS notification_log_due_idx ON notification_log (not_before) WHERE status = 'queued';
CREATE INDEX IF NOT EXISTS notification_log_user_idx ON notification_log (user_id, created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS notification_log_one_a_day ON notification_log (user_id, local_day)
    WHERE status IN ('sending', 'sent') OR reason = 'interrupted';

ALTER TABLE notification_preferences ENABLE ROW LEVEL SECURITY;
ALTER TABLE notification_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON notification_preferences, notification_log FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON notification_preferences, notification_log TO service_role;

-- ---- preferences (contract 07 §5.4) ----------------------------------------

CREATE OR REPLACE FUNCTION notification_preferences_json(p_user UUID)
RETURNS JSONB
LANGUAGE sql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT jsonb_build_object(
        'briefReady',   COALESCE((SELECT brief_ready   FROM notification_preferences WHERE user_id = p_user), true),
        'episodeReady', COALESCE((SELECT episode_ready FROM notification_preferences WHERE user_id = p_user), true),
        'questions',    COALESCE((SELECT questions     FROM notification_preferences WHERE user_id = p_user), true),
        'checkIns',     COALESCE((SELECT check_ins     FROM notification_preferences WHERE user_id = p_user), true));
$$;

-- Any subset: a NULL argument leaves that switch as it is. Answers the full set.
CREATE OR REPLACE FUNCTION notification_preferences_set(p_user UUID, p_brief_ready BOOLEAN, p_episode_ready BOOLEAN, p_questions BOOLEAN, p_check_ins BOOLEAN)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    INSERT INTO notification_preferences (user_id, brief_ready, episode_ready, questions, check_ins)
    VALUES (p_user, COALESCE(p_brief_ready, true), COALESCE(p_episode_ready, true), COALESCE(p_questions, true), COALESCE(p_check_ins, true))
    ON CONFLICT (user_id) DO UPDATE
        SET brief_ready   = COALESCE(p_brief_ready,   notification_preferences.brief_ready),
            episode_ready = COALESCE(p_episode_ready, notification_preferences.episode_ready),
            questions     = COALESCE(p_questions,     notification_preferences.questions),
            check_ins     = COALESCE(p_check_ins,     notification_preferences.check_ins),
            updated_at    = now();
    RETURN notification_preferences_json(p_user);
END;
$$;

-- The phone's zone, remembered when it registers for push, so quiet hours are
-- the person's own. A zone this Postgres doesn't know is never stored (as 022).
CREATE OR REPLACE FUNCTION user_remember_zone(p_user UUID, p_zone TEXT)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    -- The same shape the sender accepts (backend src/push/schedule.ts isRealZone): a zone stored here is one it can use.
    IF p_zone IS NULL OR length(p_zone) > 64 OR p_zone !~ '^(UTC|[A-Za-z_]+(/[A-Za-z0-9_+-]+){1,2})$' THEN
        RETURN;
    END IF;
    BEGIN
        PERFORM now() AT TIME ZONE p_zone;
    EXCEPTION WHEN invalid_parameter_value THEN
        RETURN;
    END;
    UPDATE users SET time_zone = p_zone WHERE id = p_user AND time_zone IS DISTINCT FROM p_zone;
END;
$$;

-- ---- the sender -------------------------------------------------------------

-- What became ready since p_since for people who have a phone registered and
-- have no row for it yet, as a JSON array (one shape for every driver).
-- `enabled` is the person's switch for that kind.
CREATE OR REPLACE FUNCTION push_discover(p_since TIMESTAMPTZ, p_limit INTEGER)
RETURNS JSONB
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_episodes JSONB;
    v_briefs JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(to_jsonb(x)), '[]'::jsonb) INTO v_episodes FROM (
        SELECT e.user_id, 'episodeReady'::TEXT AS kind, e.id AS ref_id, e.created_at AS ready_at,
               CASE WHEN e.duration_seconds > 0 THEN GREATEST(1, round(e.duration_seconds / 60.0))::INTEGER END AS minutes,
               u.time_zone, COALESCE(p.episode_ready, true) AS enabled,
               (e.generation_type = 'first') AS first
          FROM podcast_episodes e
          JOIN users u ON u.id = e.user_id
          LEFT JOIN notification_preferences p ON p.user_id = e.user_id
         WHERE e.status = 'ready' AND e.created_at >= p_since
           AND EXISTS (SELECT 1 FROM devices d WHERE d.user_id = e.user_id)
           AND NOT EXISTS (SELECT 1 FROM notification_log n WHERE n.kind = 'episodeReady' AND n.ref_id = e.id)
         ORDER BY e.created_at
         LIMIT p_limit) x;
    -- Briefs are the brain's table. If it is not there, or not yet in the shape this reads (brain 155's
    -- audio columns), there are no brief pushes and the episodes above are still answered.
    BEGIN
        SELECT COALESCE(jsonb_agg(to_jsonb(x)), '[]'::jsonb) INTO v_briefs FROM (
            SELECT b.user_id, 'briefReady'::TEXT AS kind, b.id AS ref_id, b.audio_updated_at AS ready_at,
                   CASE WHEN b.audio_duration_seconds > 0 THEN GREATEST(1, round(b.audio_duration_seconds / 60.0))::INTEGER END AS minutes,
                   u.time_zone, COALESCE(p.brief_ready, true) AS enabled
              FROM daily_briefs b
              JOIN users u ON u.id = b.user_id
              LEFT JOIN notification_preferences p ON p.user_id = b.user_id
             WHERE b.audio_status = 'ready' AND b.kind = 'brief' AND b.audio_updated_at >= p_since
               AND u.daily_brief_enabled  -- contract 07 §5.1: a brief push only while the daily brief is on
               AND EXISTS (SELECT 1 FROM devices d WHERE d.user_id = b.user_id)
               AND NOT EXISTS (SELECT 1 FROM notification_log n WHERE n.kind = 'briefReady' AND n.ref_id = b.id)
             ORDER BY b.audio_updated_at
             LIMIT p_limit) x;
    EXCEPTION WHEN undefined_table OR undefined_column THEN
        v_briefs := '[]'::jsonb;
    END;
    RETURN v_episodes || v_briefs;
END;
$$;

-- One row per ready thing, once: a repeat is a no-op and answers NULL.
-- p_status is 'queued' (with words) or 'dropped' (with a reason and no words).
CREATE OR REPLACE FUNCTION push_enqueue(p_user UUID, p_kind TEXT, p_ref UUID, p_title TEXT, p_body TEXT, p_words TEXT,
                                        p_status TEXT, p_reason TEXT, p_not_before TIMESTAMPTZ, p_expires_at TIMESTAMPTZ)
RETURNS UUID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    INSERT INTO notification_log (user_id, kind, ref_id, title, body, words, status, reason, not_before, expires_at)
    SELECT p_user, p_kind, p_ref, p_title, p_body, p_words, p_status, p_reason, p_not_before, p_expires_at
     WHERE p_status IN ('queued', 'dropped') AND EXISTS (SELECT 1 FROM users WHERE id = p_user)
    ON CONFLICT (kind, ref_id) DO NOTHING
    RETURNING id;
$$;

-- The queued rows whose time has come, with what the sender needs to decide:
-- the person's zone, their switch for that kind as it is NOW, and their phones.
CREATE OR REPLACE FUNCTION push_due(p_now TIMESTAMPTZ, p_limit INTEGER)
RETURNS JSONB
LANGUAGE sql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT COALESCE(jsonb_agg(to_jsonb(x)), '[]'::jsonb) FROM (
        SELECT n.id, n.user_id, n.kind, n.ref_id, n.title, n.body, n.created_at, n.expires_at, u.time_zone,
               COALESCE(CASE n.kind WHEN 'episodeReady' THEN p.episode_ready ELSE p.brief_ready END, true) AS enabled,
               (n.kind = 'episodeReady' AND EXISTS (SELECT 1 FROM podcast_episodes e WHERE e.id = n.ref_id AND e.generation_type = 'first')) AS first,
               COALESCE((SELECT jsonb_agg(jsonb_build_object('token', d.token, 'environment', d.environment) ORDER BY d.last_seen_at DESC)
                           FROM devices d WHERE d.user_id = n.user_id), '[]'::jsonb) AS devices
          FROM notification_log n
          JOIN users u ON u.id = n.user_id
          LEFT JOIN notification_preferences p ON p.user_id = n.user_id
         WHERE n.status = 'queued' AND n.not_before <= p_now
         ORDER BY n.not_before
         LIMIT p_limit) x;
$$;

-- Takes the person's one push for p_day: true only for the first claim of that
-- person and day, and only while that kind is still switched on (read in the
-- same statement). The partial unique index is the rule; this is how it is asked.
-- p_day NULL is the first episode (F361): it takes no day, so it is never refused
-- for the day and never uses it up; the switch is still re-read.
CREATE OR REPLACE FUNCTION push_claim(p_id UUID, p_day DATE)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_rows INTEGER;
BEGIN
    UPDATE notification_log n SET status = 'sending', local_day = p_day, claimed_at = now()
     WHERE n.id = p_id AND n.status = 'queued'
       AND COALESCE((SELECT CASE n.kind WHEN 'episodeReady' THEN p.episode_ready ELSE p.brief_ready END
                       FROM notification_preferences p WHERE p.user_id = n.user_id), true);
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    RETURN v_rows = 1;
EXCEPTION WHEN unique_violation THEN
    RETURN false;
END;
$$;

-- Has this person's one push for p_day gone (or is it going)?
CREATE OR REPLACE FUNCTION push_day_taken(p_user UUID, p_day DATE)
RETURNS BOOLEAN
LANGUAGE sql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT EXISTS (SELECT 1 FROM notification_log WHERE user_id = p_user AND local_day = p_day
                    AND (status IN ('sending', 'sent') OR reason = 'interrupted'));
$$;

-- How a claimed row ended: 'sent', or 'failed' with a reason. A failure frees the
-- day, except 'interrupted' (the outcome is not known, so the day stays taken).
-- Either way the words are no longer needed and are blanked.
CREATE OR REPLACE FUNCTION push_finish(p_id UUID, p_status TEXT, p_reason TEXT)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    UPDATE notification_log
       SET status = p_status, reason = p_reason, title = '', body = '',
           sent_at = CASE WHEN p_status = 'sent' THEN now() END,
           local_day = CASE WHEN p_status = 'sent' OR p_reason = 'interrupted' THEN local_day END
     WHERE id = p_id AND status = 'sending' AND p_status IN ('sent', 'failed');
$$;

-- A claimed row Apple did not take for a reason that may pass (Apple busy, our key
-- or topic wrong): back to queued for a later try, and the day is free again. A
-- repeat that does arrive twice replaces itself on the phone (apns-collapse-id).
CREATE OR REPLACE FUNCTION push_release(p_id UUID, p_reason TEXT, p_not_before TIMESTAMPTZ)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    UPDATE notification_log SET status = 'queued', reason = p_reason, not_before = p_not_before, local_day = NULL, claimed_at = NULL
     WHERE id = p_id AND status = 'sending';
$$;

-- A queued row that will not be sent (switched off, stale, the day is taken).
CREATE OR REPLACE FUNCTION push_drop(p_id UUID, p_reason TEXT)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    UPDATE notification_log SET status = 'dropped', reason = p_reason, title = '', body = '' WHERE id = p_id AND status = 'queued';
$$;

-- A queued row that waits for another time (the day is taken and it keeps until tomorrow).
CREATE OR REPLACE FUNCTION push_hold(p_id UUID, p_not_before TIMESTAMPTZ)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    UPDATE notification_log SET not_before = p_not_before WHERE id = p_id AND status = 'queued';
$$;

-- Housekeeping: a send the server died in the middle of is failed, never resent,
-- and keeps its day (it may have arrived); rows older than 30 days go. Answers how many of each.
CREATE OR REPLACE FUNCTION push_sweep(p_now TIMESTAMPTZ)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_interrupted INTEGER;
    v_purged INTEGER;
BEGIN
    UPDATE notification_log SET status = 'failed', reason = 'interrupted', title = '', body = ''
     WHERE status = 'sending' AND claimed_at < p_now - INTERVAL '10 minutes';
    GET DIAGNOSTICS v_interrupted = ROW_COUNT;
    DELETE FROM notification_log WHERE created_at < p_now - INTERVAL '30 days';
    GET DIAGNOSTICS v_purged = ROW_COUNT;
    RETURN jsonb_build_object('interrupted', v_interrupted, 'purged', v_purged);
END;
$$;

-- A token Apple says is dead: that token in that environment, whoever holds it.
CREATE OR REPLACE FUNCTION device_remove(p_token TEXT, p_environment TEXT)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    DELETE FROM devices WHERE token = p_token AND environment = p_environment;
$$;

REVOKE ALL ON FUNCTION notification_preferences_json(UUID) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION notification_preferences_set(UUID, BOOLEAN, BOOLEAN, BOOLEAN, BOOLEAN) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION user_remember_zone(UUID, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION push_discover(TIMESTAMPTZ, INTEGER) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION push_enqueue(UUID, TEXT, UUID, TEXT, TEXT, TEXT, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION push_due(TIMESTAMPTZ, INTEGER) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION push_claim(UUID, DATE) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION push_day_taken(UUID, DATE) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION push_finish(UUID, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION push_drop(UUID, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION push_release(UUID, TEXT, TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION push_hold(UUID, TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION push_sweep(TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION device_remove(TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION notification_preferences_json(UUID) TO service_role;
GRANT EXECUTE ON FUNCTION notification_preferences_set(UUID, BOOLEAN, BOOLEAN, BOOLEAN, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION user_remember_zone(UUID, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION push_discover(TIMESTAMPTZ, INTEGER) TO service_role;
GRANT EXECUTE ON FUNCTION push_enqueue(UUID, TEXT, UUID, TEXT, TEXT, TEXT, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ) TO service_role;
GRANT EXECUTE ON FUNCTION push_due(TIMESTAMPTZ, INTEGER) TO service_role;
GRANT EXECUTE ON FUNCTION push_claim(UUID, DATE) TO service_role;
GRANT EXECUTE ON FUNCTION push_day_taken(UUID, DATE) TO service_role;
GRANT EXECUTE ON FUNCTION push_finish(UUID, TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION push_drop(UUID, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION push_release(UUID, TEXT, TIMESTAMPTZ) TO service_role;
GRANT EXECUTE ON FUNCTION push_hold(UUID, TIMESTAMPTZ) TO service_role;
GRANT EXECUTE ON FUNCTION push_sweep(TIMESTAMPTZ) TO service_role;
GRANT EXECUTE ON FUNCTION device_remove(TEXT, TEXT) TO service_role;

-- ---- to undo this migration (nothing else depends on these) ------------------
-- DROP FUNCTION IF EXISTS notification_preferences_json(UUID);
-- DROP FUNCTION IF EXISTS notification_preferences_set(UUID, BOOLEAN, BOOLEAN, BOOLEAN, BOOLEAN);
-- DROP FUNCTION IF EXISTS user_remember_zone(UUID, TEXT);
-- DROP FUNCTION IF EXISTS push_discover(TIMESTAMPTZ, INTEGER);
-- DROP FUNCTION IF EXISTS push_enqueue(UUID, TEXT, UUID, TEXT, TEXT, TEXT, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ);
-- DROP FUNCTION IF EXISTS push_due(TIMESTAMPTZ, INTEGER);
-- DROP FUNCTION IF EXISTS push_claim(UUID, DATE);
-- DROP FUNCTION IF EXISTS push_day_taken(UUID, DATE);
-- DROP FUNCTION IF EXISTS push_finish(UUID, TEXT, TEXT);
-- DROP FUNCTION IF EXISTS push_release(UUID, TEXT, TIMESTAMPTZ);
-- DROP FUNCTION IF EXISTS push_drop(UUID, TEXT);
-- DROP FUNCTION IF EXISTS push_hold(UUID, TIMESTAMPTZ);
-- DROP FUNCTION IF EXISTS push_sweep(TIMESTAMPTZ);
-- DROP FUNCTION IF EXISTS device_remove(TEXT, TEXT);
-- DROP TABLE IF EXISTS notification_log;
-- DROP TABLE IF EXISTS notification_preferences;
