/**
 * Migration 049: the publishable key in the website's page reaches nothing.
 *
 * The database is built up to 049, then opened the way Supabase opens a new
 * project (everything granted to anon and authenticated), so the test proves
 * the migration closes production's state, not a database that was never open.
 * The last test runs over every migration: a later one that leaves a table
 * open fails here, before it is merged.
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { applyMigration, asServiceRole, freshDatabase, insertUser, type PGlite } from './support/database.js';

const FILE = '049_close_public_roles.sql';
const checkSql = readFileSync(join(__dirname, '..', '..', 'supabase', 'deploy', '049', '01-check.sql'), 'utf8');

type Problem = { problem: string; name: string };
async function problems(db: PGlite): Promise<Problem[]> {
  await db.exec('BEGIN TRANSACTION READ ONLY');
  try {
    return (await db.query<Problem>(checkSql)).rows;
  } finally {
    await db.exec('ROLLBACK');
  }
}

async function as(db: PGlite, role: 'anon' | 'authenticated', sql: string): Promise<string> {
  await db.exec(`SET ROLE ${role}`);
  try {
    return `${(await db.query(sql)).rows.length} rows`;
  } catch (e) {
    return (e as { code?: string }).code ?? 'unknown';
  } finally {
    await db.exec('RESET ROLE');
  }
}

/** What a new Supabase project grants the two public roles. */
const SUPABASE_GRANTS = `
  GRANT USAGE ON SCHEMA public TO anon, authenticated;
  GRANT ALL ON ALL TABLES IN SCHEMA public TO anon, authenticated;
  GRANT ALL ON ALL SEQUENCES IN SCHEMA public TO anon, authenticated;
  ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated;
`;

test('049 closes a database opened the way Supabase opens one, and leaves service_role as it was', async () => {
  const db = await freshDatabase({ before: '049' });
  await db.exec(SUPABASE_GRANTS);
  // One of the brain's tables, and an owner-rights function each role can call: neither is in this repo's list.
  await db.exec(`
    CREATE TABLE brain_only (id INT); INSERT INTO brain_only VALUES (1);
    CREATE FUNCTION owner_reads() RETURNS SETOF brain_only LANGUAGE sql SECURITY DEFINER AS 'SELECT * FROM brain_only';
    CREATE FUNCTION owner_only() RETURNS INT LANGUAGE sql SECURITY DEFINER AS 'SELECT 1';
    REVOKE ALL ON FUNCTION owner_only() FROM PUBLIC, service_role;
  `);
  const user = await insertUser(db);
  assert.equal(await as(db, 'anon', 'SELECT * FROM brain_only'), '1 rows', 'open before: the test starts from a real hole');
  assert.equal(await as(db, 'anon', 'SELECT * FROM owner_reads()'), '1 rows');
  assert.ok((await problems(db)).some((p) => p.name === 'processing_queue' && p.problem === 'table without row-level security'));

  await applyMigration(db, FILE);
  assert.deepEqual(await problems(db), []);
  for (const role of ['anon', 'authenticated'] as const) {
    for (const table of ['brain_only', 'categories', 'data_sources', 'processing_queue', 'users']) {
      assert.equal(await as(db, role, `SELECT * FROM ${table}`), '42501', `${role} on ${table}`);
    }
    assert.equal(await as(db, role, `INSERT INTO categories (name, display_name) VALUES ('x', 'x')`), '42501');
    assert.equal(await as(db, role, 'SELECT * FROM owner_reads()'), '42501');
  }
  await asServiceRole(db, async () => {
    assert.equal((await db.query('SELECT id FROM users WHERE id = $1', [user])).rows.length, 1);
    assert.equal((await db.query('SELECT * FROM owner_reads()')).rows.length, 1);
    await db.query(`INSERT INTO categories (name, display_name) VALUES ('still-works', 'still works')`);
    await assert.rejects(db.query('SELECT owner_only()'), 'a function service_role could not call stays that way');
  });

  await db.exec('CREATE TABLE made_later (id INT)');
  assert.equal(await as(db, 'anon', 'SELECT * FROM made_later'), '42501', 'a later table starts closed');
  await applyMigration(db, FILE); // again: no error
});

test('every table every migration makes has row-level security, and no owner-rights function is public', async () => {
  const db = await freshDatabase();
  assert.deepEqual(await problems(db), []);
});
