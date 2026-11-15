-- ============================================================================
-- 042: a short title on a journal entry (J.titles, change 8, F122)
--
-- Goal: every journal gets a 2 to 5 word title that fits one line in the list
-- on the left. The brain writes it after the entry is sent (POST /titles, a
-- small model, checked in code); the backend stores it here; the list and the
-- entry carry it. Until a title exists the phone shows the person's first
-- words, cut at a whole word.
--
-- Where it lives: the row's metadata, next to the send's key
--   metadata.journal_title          the title, 1 to 80 characters
--   metadata.journal_title_source   'auto' (the title writer) | 'person' (a rename)
-- No new column and no new table: raw_content is not altered, so this takes no
-- lock on the busiest table. When journal threads land (041, journal_threads
-- has title and title_source with the same two values), a thread's title lives
-- on its row there; an old entry that is a one-message thread keeps showing the
-- title stored here.
--
-- This adds or re-declares, all with unchanged signatures for existing ones:
--   entry_fields_json  023's function plus 'title' (null when there is none)
--   entry_json         022's function plus 'title'
--   entry_set_title    stores a title on the person's own sent entry. An 'auto'
--                      title never replaces a 'person' one. Answers
--                      'set' | 'kept' (a person's title stays) | 'not_found' | 'invalid'
-- Additive. RLS unchanged; service_role only. Files only: never applied to
-- production by an agent.
-- ============================================================================

CREATE OR REPLACE FUNCTION entry_fields_json(
    p_id UUID, p_content_type TEXT, p_content TEXT, p_content_date TIMESTAMPTZ, p_created_at TIMESTAMPTZ,
    p_processing_status TEXT, p_metadata JSONB, p_zone TEXT
)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT jsonb_build_object(
        'id', p_id,
        'content_type', p_content_type,
        'content', p_content,
        'at', COALESCE(p_content_date, p_created_at),
        'at_us', (extract(epoch FROM COALESCE(p_content_date, p_created_at)) * 1000000)::bigint,
        'day', (COALESCE(p_content_date, p_created_at) AT TIME ZONE p_zone)::date,
        'processing_status', p_processing_status,
        'client_entry_id', p_metadata->>'client_entry_id',
        'title', NULLIF(btrim(p_metadata->>'journal_title'), '')
    );
$$;

CREATE OR REPLACE FUNCTION entry_json(r raw_content, p_zone TEXT)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT jsonb_build_object(
        'id', r.id,
        'content_type', r.content_type,
        'content', r.content,
        'at', COALESCE(r.content_date, r.created_at),
        'day', (COALESCE(r.content_date, r.created_at) AT TIME ZONE p_zone)::date,
        'processing_status', r.processing_status,
        'client_entry_id', r.metadata->>'client_entry_id',
        'title', NULLIF(btrim(r.metadata->>'journal_title'), '')
    );
$$;

-- Stores a title on one entry of the person's own (p_types is the "sent by the
-- person" set, as on every entry function). The row is locked for the check and
-- the write, so a rename and the title writer can't cross: whichever comes
-- second sees the first. Only metadata changes; the words, the dates and the
-- reading state are untouched.
CREATE OR REPLACE FUNCTION entry_set_title(p_user UUID, p_id UUID, p_types TEXT[], p_title TEXT, p_source TEXT)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_title TEXT := btrim(regexp_replace(COALESCE(p_title, ''), '\s+', ' ', 'g'));
    v_metadata JSONB;
BEGIN
    IF p_source IS NULL OR p_source NOT IN ('auto', 'person') OR char_length(v_title) < 1 OR char_length(v_title) > 80 THEN
        RETURN 'invalid';
    END IF;
    -- A row whose metadata is not a JSON object (SQL NULL, JSON null, a string, an
    -- array: the old /content path stored what the client sent) is read as '{}'.
    -- Merging onto a non-object would turn the column into an array.
    SELECT CASE WHEN jsonb_typeof(metadata) = 'object' THEN metadata ELSE '{}'::jsonb END INTO v_metadata
      FROM raw_content
     WHERE id = p_id AND user_id = p_user AND content_type = ANY(p_types)
       FOR UPDATE;
    IF NOT FOUND THEN
        RETURN 'not_found';
    END IF;
    IF p_source = 'auto' AND v_metadata->>'journal_title_source' = 'person' THEN
        RETURN 'kept';
    END IF;
    UPDATE raw_content
       SET metadata = v_metadata || jsonb_build_object('journal_title', v_title, 'journal_title_source', p_source)
     WHERE id = p_id AND user_id = p_user;
    RETURN 'set';
END;
$$;

REVOKE ALL ON FUNCTION entry_fields_json(UUID, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ, TEXT, JSONB, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION entry_json(raw_content, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION entry_set_title(UUID, UUID, TEXT[], TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION entry_fields_json(UUID, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ, TEXT, JSONB, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION entry_json(raw_content, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION entry_set_title(UUID, UUID, TEXT[], TEXT, TEXT) TO service_role;
