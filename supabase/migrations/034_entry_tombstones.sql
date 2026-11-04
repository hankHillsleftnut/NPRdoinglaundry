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
--   entry_tombstone   records the delete (entry id + the send's key) for the person, and
--                     prunes that person's tombstones older than 90 days (bounded)
--   entry_tombstoned  was this id deleted through a door (a repeat DELETE answers 200)
--   entry_create      022's function, same signature, plus one check before the
--                     insert: a tombstoned key answers { outcome: 'deleted' }
-- Account deletion removes tombstones by cascade. Additive.
-- Files only: never applied to production by an agent.
-- ============================================================================

CREATE TABLE IF NOT EXISTS entry_tombstones (
    user_id         UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    entry_id        UUID NOT NULL,
    client_entry_id TEXT,
    deleted_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, entry_id)
);
-- The key a replay of the send carries (an old-app entry has none).
CREATE UNIQUE INDEX IF NOT EXISTS entry_tombstones_client_key
    ON entry_tombstones (user_id, client_entry_id) WHERE client_entry_id IS NOT NULL;
ALTER TABLE entry_tombstones ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON entry_tombstones FROM PUBLIC, anon, authenticated;

-- Records one delete of the person's own entry of these types, reading the send's key from the row
-- itself (so the legacy DELETE /content/:id writes the same tombstone as the door). Returns false when
-- there is no such row (nothing written). Called BEFORE the brain forgets the row.
-- The id is kept even for an entry with no key, so a repeat DELETE of an id that is already gone can
-- answer "deleted" again (entry_tombstoned). Rows are pruned after 90 days (this person's, bounded).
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
     WHERE id = p_id AND user_id = p_user AND content_type = ANY(p_types);
    IF NOT FOUND THEN
        RETURN FALSE;
    END IF;
    -- Same lock as entry_create: a replay of this send that is mid-flight commits first, so the
    -- brain's forget (which runs after this) deletes the row it made; a later replay sees the tombstone.
    IF v_key IS NOT NULL THEN
        PERFORM pg_advisory_xact_lock(hashtext(p_user::text), hashtext(v_key));
    END IF;
    INSERT INTO entry_tombstones (user_id, entry_id, client_entry_id, deleted_at)
    VALUES (p_user, p_id, v_key, p_now)
    ON CONFLICT DO NOTHING;
    RETURN TRUE;
END;
$$;

-- Was this id of this person's deleted through a door? (A repeat DELETE answers 200 for it.)
CREATE OR REPLACE FUNCTION entry_tombstoned(p_user UUID, p_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT EXISTS (SELECT 1 FROM entry_tombstones WHERE user_id = p_user AND entry_id = p_id);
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

    -- 034: a send the person has since deleted must not come back from an outbox replay. The lock orders
    -- this check and the insert against a concurrent entry_tombstone for the same key.
    PERFORM pg_advisory_xact_lock(hashtext(p_user::text), hashtext(p_client_entry_id));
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

REVOKE ALL ON FUNCTION entry_tombstone(UUID, UUID, TEXT[], TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION entry_tombstoned(UUID, UUID) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION entry_create(UUID, TEXT, TEXT, TEXT, TIMESTAMPTZ, TEXT, TEXT, TEXT, TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION entry_tombstone(UUID, UUID, TEXT[], TIMESTAMPTZ) TO service_role;
GRANT EXECUTE ON FUNCTION entry_tombstoned(UUID, UUID) TO service_role;
GRANT EXECUTE ON FUNCTION entry_create(UUID, TEXT, TEXT, TEXT, TIMESTAMPTZ, TEXT, TEXT, TEXT, TIMESTAMPTZ) TO service_role;
