-- ============================================================================
-- 044: a deleted entry takes Retro's stored reply with it; a deleted account says so (1P review, 15 Nov)
--
-- Goal 1 (review H1, f288): "delete it" removes the entry and what Retro made from it. The reply to a typed
-- entry is asked through POST /v2/conversation, keyed by the entry's client id (clientTurnId), and 031 keeps
-- that reply's words in conversation_sends. The brain's forget (brain 157/159) removes the brain's copy; this
-- removes the backend's: entry_tombstone (034, same signature) now also deletes the person's
-- conversation_sends row for the entry's key, in the same transaction as the tombstone. A reply that lands
-- after it finds no row to finish (031's UPDATE matches nothing), and a later ask is refused by the brain
-- (the entry is gone), which gives the attempt back.
--
-- Goal 2 (review M2): the app needs proof that its account was deleted, not only that its session ended.
--   account_deletion_exists  whether the person has a deletion under way or done (account_deletions keeps
--                            the row after the users row is gone, 028), read by the refresh door to answer
--                            `account_deleted` instead of `session_revoked`.
--
-- Goal 3 (PR #408 review): a replay of the send can never slip past a delete that is committing.
--   conversation_send_begin  031's function, same signature, plus one check before the insert: under the
--                            replay-key lock entry_tombstone also takes, a tombstoned key answers
--                            { outcome: 'deleted' } (no row is made, the brain is not called). The door no
--                            longer reads entry_tombstones in a separate, unlocked call.
--   entry_tombstones_client_key_lower  (user_id, lower(client_entry_id)): the lookup above, whatever case
--                            the key was stored in (iOS sends upper case, the conversation door lower).
--
-- Locks, in the order entry_tombstone takes them: the owned raw_content row, then 'entry_link:<user>:<id>',
-- then the replay key as stored (entry_create's lock, 034), then the replay key lower-cased
-- (conversation_send_begin's lock). The other two functions take one lock each, so no cycle is possible.
-- The 'entry_link' lock is reserved for the brain's entry-link migration, which is NOT written yet (no
-- brain migration takes it today); until one does it serializes nothing and nothing here relies on it.
-- 044 depends on no brain migration. Apply 044 before deploying the backend of this PR: without it
-- conversation_send_begin never answers 'deleted'.
--
-- Additive. Functions and one small index (entry_tombstones holds 90 days of deletes); service_role only.
-- Files only: never applied to production by an agent.
-- ============================================================================

CREATE INDEX IF NOT EXISTS entry_tombstones_client_key_lower
    ON entry_tombstones (user_id, lower(client_entry_id)) WHERE client_entry_id IS NOT NULL;

CREATE OR REPLACE FUNCTION entry_tombstone(p_user UUID, p_id UUID, p_types TEXT[], p_now TIMESTAMPTZ)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_key TEXT;
BEGIN
    DELETE FROM entry_tombstones
     WHERE ctid IN (SELECT ctid FROM entry_tombstones WHERE user_id = p_user AND deleted_at < p_now - interval '90 days' LIMIT 100);
    SELECT metadata->>'client_entry_id' INTO v_key FROM raw_content
     WHERE id = p_id AND user_id = p_user AND content_type = ANY(p_types)
     FOR KEY SHARE;
    IF NOT FOUND THEN
        RETURN FALSE;
    END IF;
    -- The per-entry guard, even for old rows without a client key (reserved for the brain's entry-link
    -- migration; see the header). The row lock comes first, matching forget_entry's raw-row-first order;
    -- the replay key comes last, as in 034.
    PERFORM pg_advisory_xact_lock(hashtextextended('entry_link:' || p_user::text || ':' || p_id::text, 0));
    -- Same lock as entry_create: a replay of this send that is mid-flight commits first, so the
    -- brain's forget (which runs after this) deletes the row it made; a later replay sees the tombstone.
    IF v_key IS NOT NULL THEN
        PERFORM pg_advisory_xact_lock(hashtext(p_user::text), hashtext(v_key));
        -- conversation_send_begin locks the lower-cased key (its key is a UUID); a key stored in upper
        -- case needs that lock too, or a replay could begin between this tombstone and its commit.
        IF lower(v_key) <> v_key THEN
            PERFORM pg_advisory_xact_lock(hashtext(p_user::text), hashtext(lower(v_key)));
        END IF;
    END IF;
    INSERT INTO entry_tombstones (user_id, entry_id, client_entry_id, deleted_at)
    VALUES (p_user, p_id, v_key, p_now)
    ON CONFLICT DO NOTHING;
    -- 044: Retro's reply to this entry (asked under the entry's client id) goes with it.
    IF v_key IS NOT NULL THEN
        DELETE FROM conversation_sends WHERE user_id = p_user AND client_turn_id::text = lower(v_key);
    END IF;
    RETURN TRUE;
END;
$$;

-- 031's function with the tombstone check (the body below is otherwise 031's, unchanged).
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

    -- 044: the same lock entry_tombstone holds while it writes the tombstone and deletes this key's row.
    -- Either this call commits first (and the delete removes its row) or it sees the tombstone here.
    PERFORM pg_advisory_xact_lock(hashtext(p_user::text), hashtext(p_client_turn_id::text));
    IF EXISTS (SELECT 1 FROM entry_tombstones
                WHERE user_id = p_user AND client_entry_id IS NOT NULL
                  AND lower(client_entry_id) = p_client_turn_id::text) THEN
        RETURN jsonb_build_object('outcome', 'deleted');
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

CREATE OR REPLACE FUNCTION account_deletion_exists(p_user UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT EXISTS (SELECT 1 FROM account_deletions WHERE user_id = p_user);
$$;

REVOKE ALL ON FUNCTION entry_tombstone(UUID, UUID, TEXT[], TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION account_deletion_exists(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION entry_tombstone(UUID, UUID, TEXT[], TIMESTAMPTZ) TO service_role;
GRANT EXECUTE ON FUNCTION account_deletion_exists(UUID) TO service_role;
