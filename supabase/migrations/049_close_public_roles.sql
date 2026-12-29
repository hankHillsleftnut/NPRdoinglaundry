-- ============================================================================
-- 049: nothing in the database answers the public key
--
-- The website's page carries this project's publishable (anon) key, which is
-- normal for Supabase, so anyone can call the database's REST API as `anon`.
-- Row-level security is what stands between that and the data. A check on
-- 29 Dec found every table with personal content answering with no rows, but
-- three old tables (categories, data_sources, processing_queue) with no
-- row-level security at all, and 48 tables still granted to anon.
--
-- Nothing we run signs in as anon or authenticated: the backend and the brain
-- use service_role (or the owner), and the app only talks to the backend. So:
--   1. row-level security on every table in public that lacks it, the brain's
--      tables included when they are there;
--   2. no table or sequence privileges for anon or authenticated;
--   3. no SECURITY DEFINER function callable by them (such a function runs
--      with the owner's rights, so it walks past row-level security);
--   4. tables and sequences made later by the role running this start closed.
--
-- service_role keeps exactly what it had: it bypasses row-level security, and
-- step 3 re-grants it a function only where it could already call it.
--
-- Not touched: extension-owned objects, ordinary functions (they run with the
-- caller's rights, and after 1 and 2 the caller has none), storage, auth.
--
-- PRODUCTION: run supabase/deploy/049/01-check.sql before and after. Each
-- statement is quick; lock_timeout makes it give up, changing nothing, rather
-- than queue behind a long read. Paste the whole file as one run, so it is one
-- transaction (staging's runner adds its own). Safe to run again.
--
-- To undo one table: GRANT SELECT ON <table> TO anon; and a policy for it.
-- ============================================================================

SET LOCAL lock_timeout = '5s';

DO $$
DECLARE
  t RECORD;
  f RECORD;
  service_could BOOLEAN;
BEGIN
  FOR t IN
    SELECT c.oid::regclass AS name
    FROM pg_class c
    WHERE c.relnamespace = 'public'::regnamespace
      AND c.relkind IN ('r', 'p')
      AND NOT c.relrowsecurity
      AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_class'::regclass AND d.objid = c.oid AND d.deptype = 'e')
    ORDER BY c.relname
  LOOP
    EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY', t.name);
    RAISE NOTICE '049: row-level security on for %', t.name;
  END LOOP;

  FOR f IN
    SELECT p.oid, p.oid::regprocedure AS name
    FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace
      AND p.prosecdef
      AND p.prokind = 'f'
      AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e')
  LOOP
    service_could := has_function_privilege('service_role', f.oid, 'EXECUTE');
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f.name);
    IF service_could THEN
      EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', f.name);
    END IF;
  END LOOP;
END $$;

REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon, authenticated;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE ALL ON TABLES FROM anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE ALL ON SEQUENCES FROM anon, authenticated;

