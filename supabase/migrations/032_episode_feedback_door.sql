-- ============================================================================
-- 032: give_episode_feedback -- thumbs and a note on an episode
--      (BE.episode-feedback, W3; POST /v2/episodes/:id/feedback)
--
-- Goal: one atomic, idempotent write into the brain's `episode_feedback`
-- table (brain migration 100), so feedback works with the brain down.
--
-- What: ONE function, in ONE transaction:
--   1. the episode must be the person's own and `ready`, else 'not_found'
--      (another person's id, a missing one and one still being made look
--      the same);
--   2. an advisory lock on (user, client feedback id) serialises two sends of
--      the same id (episode_feedback is brain-owned: no unique index here;
--      staging runs backend migrations without the table);
--   3. a stored row for that id: same request hash -> 'replayed' (the stored
--      row), another hash -> 'mismatch';
--   4. otherwise one row: feedback_text = text or '', rating NULL (founder
--      Q-2b: no verdict-to-rating map yet), source tap/manual/voice
--      (given tap/typed/voice), metadata { client_feedback_id, verdict,
--      request_hash }. A verdict-only row is written processed = true (the
--      writer would otherwise fold an empty line into the directives); a row
--      with text is processed = false. -> 'created'.
-- Returns { outcome, id, verdict, created_at }.
--
-- Additive: a new function only; no table, column or row changes. RLS
-- unchanged; service_role only. File only: never applied by an agent.
-- Apply BEFORE the backend deploy that serves the door.
-- ============================================================================

CREATE OR REPLACE FUNCTION give_episode_feedback(
    p_user UUID, p_episode UUID, p_client_feedback_id TEXT, p_verdict TEXT, p_text TEXT,
    p_given TEXT, p_request_hash TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    -- RECORD, not episode_feedback%ROWTYPE: the table is the brain's and staging runs
    -- these migrations without it, so nothing here may need it at CREATE time.
    v_row RECORD;
    v_text TEXT := COALESCE(p_text, '');
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM podcast_episodes WHERE id = p_episode AND user_id = p_user AND status = 'ready'
    ) THEN
        RETURN jsonb_build_object('outcome', 'not_found');
    END IF;

    PERFORM pg_advisory_xact_lock(hashtextextended(p_user::text || ':' || p_client_feedback_id, 0));

    SELECT * INTO v_row FROM episode_feedback
     WHERE user_id = p_user AND metadata->>'client_feedback_id' = p_client_feedback_id
     ORDER BY created_at LIMIT 1;
    IF FOUND THEN
        IF v_row.metadata->>'request_hash' IS DISTINCT FROM p_request_hash THEN
            RETURN jsonb_build_object('outcome', 'mismatch');
        END IF;
        RETURN jsonb_build_object('outcome', 'replayed', 'id', v_row.id,
            'verdict', v_row.metadata->>'verdict', 'created_at', v_row.created_at);
    END IF;

    INSERT INTO episode_feedback (user_id, episode_id, feedback_text, rating, source, processed, metadata)
    VALUES (
        p_user, p_episode, v_text, NULL,
        CASE p_given WHEN 'tap' THEN 'tap' WHEN 'voice' THEN 'voice' ELSE 'manual' END,
        (v_text = ''),
        jsonb_strip_nulls(jsonb_build_object(
            'client_feedback_id', p_client_feedback_id, 'verdict', p_verdict, 'request_hash', p_request_hash))
    )
    RETURNING * INTO v_row;
    RETURN jsonb_build_object('outcome', 'created', 'id', v_row.id, 'verdict', p_verdict, 'created_at', v_row.created_at);
END;
$$;

REVOKE ALL ON FUNCTION give_episode_feedback(UUID, UUID, TEXT, TEXT, TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION give_episode_feedback(UUID, UUID, TEXT, TEXT, TEXT, TEXT, TEXT) TO service_role;
