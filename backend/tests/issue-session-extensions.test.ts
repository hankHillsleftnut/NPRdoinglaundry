/**
 * Sign-in 500 (4 Nov): issue_session ran with search_path = public and called uuid_generate_v4(),
 * which on Supabase lives in the `extensions` schema. PGlite puts it in public, so nothing caught it.
 * Here the extension is moved out of public, as on Supabase, and issue_session must still work.
 */
import assert from 'node:assert/strict';
import test from 'node:test';
import { applyMigration, asServiceRole, freshDatabase, insertUser } from './support/database.js';
import { pgliteRpc } from './support/pglite-rpc.js';
import { supabaseSessionStore } from '../src/sessions/store.js';

const FIX = '040_issue_session_builtin_uuid.sql';

test('issue_session works when uuid_generate_v4 is not in public', async () => {
  const db = await freshDatabase({ before: FIX });
  await db.exec('CREATE SCHEMA IF NOT EXISTS extensions; ALTER EXTENSION "uuid-ossp" SET SCHEMA extensions;');
  const store = supabaseSessionStore(pgliteRpc(db));
  const userId = await insertUser(db);
  const issue = () => asServiceRole(db, () => store.issue(userId, 'hash-a', '2026-11-04T00:00:00.000Z', 'iPhone', 0));

  // Before the fix: the function can't see uuid_generate_v4 (undefined function), reported by code only.
  await assert.rejects(issue, /issue_session failed \(42883\)/);

  await applyMigration(db, FIX);
  await issue();
  const { rows } = await db.query<{ n: number }>(`SELECT count(*)::int AS n FROM refresh_tokens WHERE token_hash = 'hash-a'`);
  assert.equal(rows[0]!.n, 1);
});
