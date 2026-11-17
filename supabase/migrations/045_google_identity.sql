-- 045: Google identity (B05).
--
-- A person can sign in with Google instead of Apple: users.google_user_id holds
-- the Google subject, apple_user_id becomes optional, and every user must have
-- at least one of the two. The two account-deletion functions are redefined so
-- a Google-only account (no Apple subject) deletes without an Apple step.
--
-- ALREADY IN PRODUCTION: applied by hand on 16 Nov 2026 from
-- docs/team/contracts/google-identity-migration.sql (RUN-3-google.sql), before
-- GOOGLE_SIGNIN_CLIENT_IDS was set. This file places the same SQL in the
-- numbered sequence so fresh databases (staging, tests) get it. Every statement
-- is safe to run again: running it on production changes nothing.
--
-- The two functions are redefined with CREATE OR REPLACE, which keeps the grants 028 gave them. The
-- REVOKE / GRANT at the end restates 028's anyway, so this file says who may call them on its own
-- (service_role only; nothing for PUBLIC, anon or authenticated) and a database where they were ever
-- dropped and recreated ends up locked down too.
ALTER TABLE users ALTER COLUMN apple_user_id DROP NOT NULL;
ALTER TABLE users ADD COLUMN IF NOT EXISTS google_user_id TEXT UNIQUE;
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.users'::regclass AND conname = 'users_has_identity') THEN
        ALTER TABLE users ADD CONSTRAINT users_has_identity CHECK (apple_user_id IS NOT NULL OR google_user_id IS NOT NULL);
    END IF;
END $$;

CREATE OR REPLACE FUNCTION account_deletion_prepare(p_user UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_subject TEXT;
    v_has     BOOLEAN;
    v_id      UUID;
BEGIN
    SELECT apple_user_id, apple_refresh_token_ciphertext IS NOT NULL INTO v_subject, v_has FROM users WHERE id = p_user;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('outcome', 'no_user');
    END IF;
    SELECT id INTO v_id FROM account_deletions WHERE user_id = p_user;
    RETURN jsonb_build_object('outcome', 'ok', 'apple_user_id', v_subject, 'has_apple_token', v_has, 'deletion_id', v_id);
END;
$$;

-- The lock. Returns
--   { outcome: 'locked', id, created }            locked now (created true) or already
--   { outcome: 'apple_confirmation_required' }    Apple required, no token kept or given: nothing changed
--   { outcome: 'no_user' }
CREATE OR REPLACE FUNCTION lock_account_for_deletion(
    p_user UUID, p_now TIMESTAMPTZ, p_apple_enabled BOOLEAN, p_apple_ciphertext TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_subject TEXT;
    v_cipher TEXT;
    v_id     UUID;
BEGIN
    -- The users row lock serializes two requests from the same person.
    SELECT apple_user_id, apple_refresh_token_ciphertext INTO v_subject, v_cipher FROM users WHERE id = p_user FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('outcome', 'no_user');
    END IF;

    SELECT id INTO v_id FROM account_deletions WHERE user_id = p_user;
    IF FOUND THEN
        RETURN jsonb_build_object('outcome', 'locked', 'id', v_id, 'created', false);
    END IF;

    IF p_apple_enabled AND v_subject IS NOT NULL AND p_apple_ciphertext IS NULL AND v_cipher IS NULL THEN
        RETURN jsonb_build_object('outcome', 'apple_confirmation_required');
    END IF;

    IF p_apple_enabled AND v_subject IS NOT NULL AND p_apple_ciphertext IS NOT NULL THEN
        UPDATE users SET apple_refresh_token_ciphertext = p_apple_ciphertext, apple_refresh_token_at = p_now WHERE id = p_user;
    END IF;

    UPDATE users SET access = 'suspended', token_version = token_version + 1 WHERE id = p_user;
    DELETE FROM refresh_grace WHERE token_hash IN (SELECT token_hash FROM refresh_tokens WHERE user_id = p_user);
    UPDATE refresh_tokens SET revoked_at = p_now WHERE user_id = p_user AND revoked_at IS NULL;

    INSERT INTO account_deletions (user_id, state, apple, next_run_at, created_at)
    VALUES (p_user, 'requested', CASE WHEN p_apple_enabled AND v_subject IS NOT NULL THEN NULL ELSE 'skipped' END, p_now, p_now)
    RETURNING id INTO v_id;
    RETURN jsonb_build_object('outcome', 'locked', 'id', v_id, 'created', true);
END;
$$;

-- 028's privileges for the two functions redefined above, restated (service_role only).
REVOKE ALL ON FUNCTION account_deletion_prepare(UUID) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION lock_account_for_deletion(UUID, TIMESTAMPTZ, BOOLEAN, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION account_deletion_prepare(UUID) TO service_role;
GRANT EXECUTE ON FUNCTION lock_account_for_deletion(UUID, TIMESTAMPTZ, BOOLEAN, TEXT) TO service_role;
