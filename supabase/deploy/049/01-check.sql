-- 049, the check. Reads only the catalog, changes nothing, shows no one's data.
-- Paste it in the Supabase SQL editor before and after migration 049.
-- After: no rows at all. Any row is something the public key can still reach.
SELECT 'table without row-level security' AS problem, c.relname::text AS name
FROM pg_class c
WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p') AND NOT c.relrowsecurity
  AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_class'::regclass AND d.objid = c.oid AND d.deptype = 'e')
UNION ALL
SELECT 'granted to ' || r.role, c.relname::text
FROM pg_class c CROSS JOIN (VALUES ('anon'), ('authenticated')) AS r(role)
WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p', 'v', 'm')
  AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_class'::regclass AND d.objid = c.oid AND d.deptype = 'e')
  AND has_table_privilege(r.role, c.oid, 'SELECT, INSERT, UPDATE, DELETE')
UNION ALL
SELECT 'owner-rights function callable by ' || r.role, p.oid::regprocedure::text
FROM pg_proc p CROSS JOIN (VALUES ('anon'), ('authenticated')) AS r(role)
WHERE p.pronamespace = 'public'::regnamespace AND p.prosecdef AND p.prokind = 'f'
  AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e')
  AND has_function_privilege(r.role, p.oid, 'EXECUTE')
ORDER BY 1, 2;
