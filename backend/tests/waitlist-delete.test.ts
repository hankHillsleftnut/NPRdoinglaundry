import test from 'node:test';
import assert from 'node:assert/strict';
import { asServiceRole, freshDatabase, insertUser } from './support/database.js';

test('deleting an account takes that email off the website waitlist, and nobody else\'s (migration 053)', async () => {
  const db = await freshDatabase();
  const me = await insertUser(db);
  const other = await insertUser(db);
  const noEmail = await insertUser(db);
  await db.query('UPDATE users SET email = $2 WHERE id = $1', [me, 'Me@Example.com']);
  await db.query('UPDATE users SET email = $2 WHERE id = $1', [other, 'other@example.com']);
  await db.query('UPDATE users SET email = NULL WHERE id = $1', [noEmail]);
  await db.exec(`INSERT INTO waitlist (source, email) VALUES ('web', 'me@example.com'), ('web', 'other@example.com'), ('web', 'stranger@example.com')`);
  await asServiceRole(db, async () => {
    await db.query('DELETE FROM users WHERE id = $1', [me]);
    await db.query('DELETE FROM users WHERE id = $1', [noEmail]);
  });
  const { rows } = await db.query<{ email: string }>('SELECT email FROM waitlist ORDER BY email');
  assert.deepEqual(rows.map((r) => r.email), ['other@example.com', 'stranger@example.com']);
  await db.close();
});
