-- BE.shares: save one shared link/text and its choice metadata atomically.
-- entry_create owns idempotency; only a newly created row receives metadata.
CREATE OR REPLACE FUNCTION share_create(
    p_user UUID, p_client_entry_id TEXT, p_content TEXT, p_content_date TIMESTAMPTZ,
    p_request_hash TEXT, p_app_version TEXT, p_zone TEXT, p_now TIMESTAMPTZ, p_extra JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_result JSONB;
    v_row raw_content%ROWTYPE;
BEGIN
    v_result := entry_create(p_user, p_client_entry_id, 'shared_link', p_content, p_content_date,
                             p_request_hash, p_app_version, p_zone, p_now);
    IF v_result->>'outcome' = 'created' THEN
        UPDATE raw_content SET metadata = metadata || jsonb_strip_nulls(p_extra)
         WHERE id = (v_result->'entry'->>'id')::uuid AND user_id = p_user
         RETURNING * INTO v_row;
        v_result := jsonb_build_object('outcome', 'created', 'entry', entry_json(v_row, resolve_zone(p_user, p_zone)));
    END IF;
    RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION share_create(UUID, TEXT, TEXT, TIMESTAMPTZ, TEXT, TEXT, TEXT, TIMESTAMPTZ, JSONB) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION share_create(UUID, TEXT, TEXT, TIMESTAMPTZ, TEXT, TEXT, TEXT, TIMESTAMPTZ, JSONB) TO service_role;
