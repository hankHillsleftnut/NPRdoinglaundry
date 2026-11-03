-- ============================================================================
-- 034: a deleted entry stays deleted (BE1.5b, delete)
--
-- Goal: DELETE /v2/entries/:id removes an entry and everything the brain read
-- from it, and a late replay of the original send (a 201 the phone never
-- heard) cannot bring it back.
--
-- Why: POST /v2/entries is idempotent on clientEntryId through 022's unique
-- index. Once the brain has deleted the row, that index no longer sees the
-- key, so a replay would create the entry again. The door writes a tombstone
-- (user, clientEntryId) BEFORE it calls the brain's forget, so a crash between
-- the two errs on "deleted stays deleted". This adds:
--   entry_tombstones  (user_id, client_entry_id, deleted_at); RLS on, closed to
--                     anon/authenticated, reached through the functions only
--   entry_tombstone   insert ON CONFLICT DO NOTHING for the person, and prune
--                     that person's tombstones older than 90 days (bounded)
--   entry_create      022's function, same signature, plus one check before the
--                     insert: a tombstoned key answers { outcome: 'deleted' }
-- Account deletion removes tombstones by cascade. Additive.
-- Files only: never applied to production by an agent.
-- ============================================================================

CREATE TABLE IF NOT EXISTS entry_tombstones (
    user_id         UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    client_entry_id TEXT NOT NULL,
    deleted_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, client_entry_id)
);
ALTER TABLE entry_tombstones ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON entry_tombstones FROM PUBLIC, anon, authenticated;

-- Records one delete. p_id is the entry's id; the key is what a replay carries.
-- A NULL key (an entry from the old app) has no send to replay: nothing is written.
CREATE OR REPLACE FUNCTION entry_tombstone(p_user UUID, p_id UUID, p_client_entry_id TEXT, p_now TIMESTAMPTZ)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    -- Bounded prune: this person's rows past 90 days (a replay that old is not coming).
    DELETE FROM entry_tombstones
     WHERE ctid IN (SELECT ctid FROM entry_tombstones WHERE user_id = p_user AND deleted_at < p_now - interval '90 days' LIMIT 100);
    IF p_client_entry_id IS NULL THEN
        RETURN;
    END IF;
    INSERT INTO entry_tombstones (user_id, client_entry_id, deleted_at)
    VALUES (p_user, p_client_entry_id, p_now)
    ON CONFLICT (user_id, client_entry_id) DO NOTHING;
END;
$$;

-- 022's entry_create, with the tombstone check:
--   { outcome: 'created' | 'replayed', entry } | { outcome: 'mismatch' } | { outcome: 'no_user' } | { outcome: 'deleted' }
CREATE OR REPLACE FUNCTION entry_create(
    p_user UUID, p_client_entry_id TEXT, p_content_type TEXT, p_content TEXT, p_content_date TIMESTAMPTZ,
    p_request_hash TEXT, p_app_version TEXT, p_zone TEXT, p_now TIMESTAMPTZ
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_zone TEXT;
    v_row raw_content%ROWTYPE;
BEGIN
    v_zone := resolve_zone(p_user, p_zone);
    IF v_zone IS NULL THEN
        RETURN jsonb_build_object('outcome', 'no_user');
    END IF;

    -- 034: a send the person has since deleted must not come back from an outbox replay.
    IF EXISTS (SELECT 1 FROM entry_tombstones WHERE user_id = p_user AND client_entry_id = p_client_entry_id) THEN
        RETURN jsonb_build_object('outcome', 'deleted');
    END IF;

    INSERT INTO raw_content (user_id, content_type, content, content_date, metadata, processing_status, created_at)
    VALUES (p_user, p_content_type, p_content, p_content_date,
            jsonb_strip_nulls(jsonb_build_object('client_entry_id', p_client_entry_id, 'request_hash', p_request_hash, 'app_version', p_app_version)),
            'pending', p_now)
    ON CONFLICT (user_id, (metadata->>'client_entry_id')) WHERE metadata->>'client_entry_id' IS NOT NULL DO NOTHING
    RETURNING * INTO v_row;
    IF FOUND THEN
        RETURN jsonb_build_object('outcome', 'created', 'entry', entry_json(v_row, v_zone));
    END IF;

    SELECT * INTO v_row FROM raw_content WHERE user_id = p_user AND metadata->>'client_entry_id' = p_client_entry_id;
    IF NOT FOUND THEN
        -- Gone between the conflict and the read; the caller retries.
        RAISE EXCEPTION 'entry_create: conflict but no row' USING ERRCODE = 'serialization_failure';
    END IF;
    IF v_row.metadata->>'request_hash' IS DISTINCT FROM p_request_hash THEN
        RETURN jsonb_build_object('outcome', 'mismatch');
    END IF;
    RETURN jsonb_build_object('outcome', 'replayed', 'entry', entry_json(v_row, v_zone));
END;
$$;

REVOKE ALL ON FUNCTION entry_tombstone(UUID, UUID, TEXT, TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION entry_create(UUID, TEXT, TEXT, TEXT, TIMESTAMPTZ, TEXT, TEXT, TEXT, TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION entry_tombstone(UUID, UUID, TEXT, TIMESTAMPTZ) TO service_role;
GRANT EXECUTE ON FUNCTION entry_create(UUID, TEXT, TEXT, TEXT, TIMESTAMPTZ, TEXT, TEXT, TEXT, TIMESTAMPTZ) TO service_role;
