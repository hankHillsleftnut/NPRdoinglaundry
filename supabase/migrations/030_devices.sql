-- ============================================================================
-- 030: devices, the push tokens the sender (BR.push) will read (BE.devices)
--      (030: claimed for this bite in pipeline/migrations.md)
--
-- Goal: POST /v2/devices registers an iPhone's push token to a person and
-- DELETE /v2/devices/:token takes it back (contract 01 §7, contract 07 §5).
--
-- Why: a push token belongs to a phone, not a person. A shared phone or a new
-- sign-in must never leave the last person's token reaching the next one:
--   * the primary key is (token, environment): a sandbox token never gets a
--     production push;
--   * device_register is ONE statement: a token held by someone else MOVES to
--     the caller (user_id is overwritten), so there is never a moment when two
--     people hold it, and a repeat keeps created_at and refreshes last_seen_at;
--   * device_unregister deletes only the caller's own rows and never errors
--     for a missing or foreign token, so it can't reveal whose token it is.
-- Account deletion needs no code: user_id cascades.
--
-- Additive. RLS on with no policies and every grant revoked: only the server
-- (service_role) reads or writes. Files only: never applied to production by
-- an agent.
-- ============================================================================

CREATE TABLE IF NOT EXISTS devices (
    token        TEXT        NOT NULL,
    environment  TEXT        NOT NULL CHECK (environment IN ('sandbox', 'production')),
    user_id      UUID        NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    app_version  TEXT,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_seen_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (token, environment)
);

CREATE INDEX IF NOT EXISTS devices_user_id_idx ON devices (user_id);

ALTER TABLE devices ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON devices FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON devices TO service_role;

-- Register (or refresh, or take over) a token: one upsert.
CREATE OR REPLACE FUNCTION device_register(p_user UUID, p_token TEXT, p_environment TEXT, p_app_version TEXT)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
    INSERT INTO devices (token, environment, user_id, app_version)
    VALUES (p_token, p_environment, p_user, p_app_version)
    ON CONFLICT (token, environment) DO UPDATE
        SET user_id = EXCLUDED.user_id,
            app_version = EXCLUDED.app_version,
            last_seen_at = now();
$$;

-- Sign-out: the caller's own rows for this token, both environments. Someone
-- else's token, or none, deletes nothing and is no error.
CREATE OR REPLACE FUNCTION device_unregister(p_user UUID, p_token TEXT)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
    DELETE FROM devices WHERE token = p_token AND user_id = p_user;
$$;

REVOKE ALL ON FUNCTION device_register(UUID, TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION device_unregister(UUID, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION device_register(UUID, TEXT, TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION device_unregister(UUID, TEXT) TO service_role;
