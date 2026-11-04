-- 040: issue_session mints its family id with gen_random_uuid() (built into Postgres).
--
-- ALREADY APPLIED TO PRODUCTION on 4 Nov by hand (pipeline/deploy/fix-issue-session.sql).
-- This file brings the repo in step. Running it again is harmless: CREATE OR REPLACE with the same body.
--
-- Why: sign-in failed with a 500 (`auth.apple`, code `internal`). issue_session runs with
-- search_path = public, and on Supabase uuid_generate_v4() lives in the `extensions` schema, so the
-- call could not be found. gen_random_uuid() is always visible. Only that one call changes.
-- Same name and arguments as 025's, so its grants (service_role only) stay. No data is touched.
CREATE OR REPLACE FUNCTION issue_session(
    p_user UUID, p_token_hash TEXT, p_now TIMESTAMPTZ, p_device TEXT, p_token_version INTEGER
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE v_id UUID;
BEGIN
    INSERT INTO refresh_tokens (user_id, family_id, token_hash, created_at, expires_at, absolute_expires_at, device_label, token_version)
    VALUES (p_user, gen_random_uuid(), p_token_hash, p_now, p_now + INTERVAL '60 days', p_now + INTERVAL '180 days', p_device, p_token_version)
    RETURNING id INTO v_id;
    RETURN v_id;
END;
$$;
