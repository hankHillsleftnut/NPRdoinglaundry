-- ============================================================================
-- 031: what you write to Retro reaches it once (BE.conversation)
--      (031: claimed in pipeline/migrations.md; 030 is BE.devices)
--
-- Goal: `POST /v2/conversation` answers an outbox retry with the reply it
-- already has instead of sending the person's words to the brain twice.
--
-- Why: the brain's POST /conversation is not idempotent: every call saves the
-- person's words and makes up to three model calls. The app retries a send
-- until it hears back, so the backend keeps one row per (person, clientTurnId):
--   conversation_sends  state 'pending' while the brain is working, 'done' with
--                       the reply the app was given. It stores a HASH of the
--                       text, never the text, and never a sentence the brain's
--                       guard cut.
--   conversation_send_begin           takes the key (or says who holds it),
--                                     and prunes rows older than 48 hours
--   conversation_send_finish          pending -> done, with the reply
--   conversation_send_forget_attempt  deletes a pending row the brain never
--                                     saw, so the retry calls it again
-- Account deletion removes a person's rows by the foreign key's cascade.
--
-- Additive. RLS on, no policies; nothing for anon/authenticated; service_role
-- only, through the functions (022's pattern). Files only: never applied to
-- production by an agent.
-- ============================================================================

CREATE TABLE IF NOT EXISTS conversation_sends (
    user_id        UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    client_turn_id UUID NOT NULL,
    text_hash      TEXT NOT NULL,
    state          TEXT NOT NULL DEFAULT 'pending' CHECK (state IN ('pending', 'done')),
    reply          JSONB,
    started_at     TIMESTAMPTZ NOT NULL,
    finished_at    TIMESTAMPTZ,
    PRIMARY KEY (user_id, client_turn_id),
    CHECK ((state = 'done') = (reply IS NOT NULL))
);
CREATE INDEX IF NOT EXISTS idx_conversation_sends_started ON conversation_sends(started_at);

ALTER TABLE conversation_sends ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON conversation_sends FROM PUBLIC, anon, authenticated, service_role;

-- Takes the key. Answers:
--   {outcome:'new'}                          the row is yours, call the brain
--   {outcome:'mismatch'}                     the key was used with other words
--   {outcome:'done', reply}                  the stored reply
--   {outcome:'pending', started_at, age_seconds}  someone holds it (the door decides in flight or lost)
--   {outcome:'no_user'}
-- Rows older than 48 hours go first (at most 200 a call).
CREATE OR REPLACE FUNCTION conversation_send_begin(p_user UUID, p_client_turn_id UUID, p_text_hash TEXT, p_now TIMESTAMPTZ)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_row conversation_sends%ROWTYPE;
    v_inserted INTEGER;
BEGIN
    DELETE FROM conversation_sends s
     WHERE (s.user_id, s.client_turn_id) IN (
         SELECT o.user_id, o.client_turn_id FROM conversation_sends o
          WHERE o.started_at < p_now - INTERVAL '48 hours' LIMIT 200);

    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_user) THEN
        RETURN jsonb_build_object('outcome', 'no_user');
    END IF;

    INSERT INTO conversation_sends (user_id, client_turn_id, text_hash, state, started_at)
    VALUES (p_user, p_client_turn_id, p_text_hash, 'pending', p_now)
    ON CONFLICT (user_id, client_turn_id) DO NOTHING;
    GET DIAGNOSTICS v_inserted = ROW_COUNT;
    IF v_inserted = 1 THEN
        RETURN jsonb_build_object('outcome', 'new');
    END IF;

    SELECT * INTO v_row FROM conversation_sends WHERE user_id = p_user AND client_turn_id = p_client_turn_id;
    IF NOT FOUND THEN
        -- Deleted between the insert and the read (a forget): the caller retries.
        RETURN jsonb_build_object('outcome', 'pending', 'started_at', p_now, 'age_seconds', 0);
    END IF;
    IF v_row.text_hash <> p_text_hash THEN
        RETURN jsonb_build_object('outcome', 'mismatch');
    END IF;
    IF v_row.state = 'done' THEN
        RETURN jsonb_build_object('outcome', 'done', 'reply', v_row.reply);
    END IF;
    RETURN jsonb_build_object(
        'outcome', 'pending',
        'started_at', v_row.started_at,
        'age_seconds', GREATEST(0, EXTRACT(EPOCH FROM (p_now - v_row.started_at))));
END;
$$;

-- pending -> done with the reply the app was given. True when it changed a row.
CREATE OR REPLACE FUNCTION conversation_send_finish(p_user UUID, p_client_turn_id UUID, p_reply JSONB, p_now TIMESTAMPTZ)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_changed INTEGER;
BEGIN
    UPDATE conversation_sends
       SET state = 'done', reply = p_reply, finished_at = p_now
     WHERE user_id = p_user AND client_turn_id = p_client_turn_id AND state = 'pending';
    GET DIAGNOSTICS v_changed = ROW_COUNT;
    RETURN v_changed = 1;
END;
$$;

-- Deletes a pending attempt the brain never saw. A done row is never deleted.
CREATE OR REPLACE FUNCTION conversation_send_forget_attempt(p_user UUID, p_client_turn_id UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_deleted INTEGER;
BEGIN
    DELETE FROM conversation_sends
     WHERE user_id = p_user AND client_turn_id = p_client_turn_id AND state = 'pending';
    GET DIAGNOSTICS v_deleted = ROW_COUNT;
    RETURN v_deleted = 1;
END;
$$;

REVOKE ALL ON FUNCTION conversation_send_begin(UUID, UUID, TEXT, TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION conversation_send_finish(UUID, UUID, JSONB, TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION conversation_send_forget_attempt(UUID, UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION conversation_send_begin(UUID, UUID, TEXT, TIMESTAMPTZ) TO service_role;
GRANT EXECUTE ON FUNCTION conversation_send_finish(UUID, UUID, JSONB, TIMESTAMPTZ) TO service_role;
GRANT EXECUTE ON FUNCTION conversation_send_forget_attempt(UUID, UUID) TO service_role;
