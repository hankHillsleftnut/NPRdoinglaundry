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
-- Brain165 uses the same owned-row -> per-entry -> client-key lock order below. This also covers
-- legacy entries with no client key, so a reply cannot start/save across an already committed tombstone.
-- Apply this version of044 before brain160/165 and deploying the entry-link brain.
--
-- Additive. Functions only; service_role only. Files only: never applied to production by an agent.
-- ============================================================================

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
    -- Same entry guard as brain165, even for old rows without a client key. The row lock comes first,
    -- matching forget_entry's raw-row-first order; the replay key comes last, as in034.
    PERFORM pg_advisory_xact_lock(hashtextextended('entry_link:' || p_user::text || ':' || p_id::text, 0));
    -- Same lock as entry_create: a replay of this send that is mid-flight commits first, so the
    -- brain's forget (which runs after this) deletes the row it made; a later replay sees the tombstone.
    IF v_key IS NOT NULL THEN
        PERFORM pg_advisory_xact_lock(hashtext(p_user::text), hashtext(v_key));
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
