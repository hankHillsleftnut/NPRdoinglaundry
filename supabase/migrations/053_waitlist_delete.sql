-- ============================================================================
-- 053: deleting an account also takes that email off the website's waitlist
--
-- Before: a waitlist row from the app goes with the account (cascade, 007). A
-- row from the website has an email and no account, so it stayed behind after
-- the person with that email deleted everything (security plan, SEC-19).
--
-- After: when an account is deleted, website rows with the same email go too.
-- Matching is by the account's own email, without case. An Apple "hide my
-- email" address will not match what was typed on the website; those rows can
-- only go by request.
--
-- Additive: one trigger. Files only: never applied to production by an agent.
-- ============================================================================

CREATE OR REPLACE FUNCTION forget_waitlist_email()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public
AS $$
BEGIN
    IF OLD.email IS NOT NULL AND OLD.email <> '' THEN
        DELETE FROM waitlist WHERE user_id IS NULL AND lower(email) = lower(OLD.email);
    END IF;
    RETURN OLD;
END;
$$;
REVOKE ALL ON FUNCTION forget_waitlist_email() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS users_forget_waitlist_email ON users;
CREATE TRIGGER users_forget_waitlist_email AFTER DELETE ON users
    FOR EACH ROW EXECUTE FUNCTION forget_waitlist_email();
