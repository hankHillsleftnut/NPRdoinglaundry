import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import express from 'express';
import type { AddressInfo } from 'node:net';
import { doorSuite } from './support/door-suite.js';
import { startHarness } from './support/harness.js';
import { applyMigration, asServiceRole, freshDatabase, insertUser } from './support/database.js';
import { mountAdmin } from '../src/routes/admin-mount.js';
import type { FeedbackInput, FeedbackRow, FeedbackStore } from '../src/feedback/store.js';

/** A line to us, "what's going on?" (contract 00 §5c; migration 052). */
const BODY = JSON.parse(readFileSync(join(__dirname, '../../docs/team/contracts/fixtures/00/feedback.request.json'), 'utf8')) as Record<string, unknown>;
const ME = '11111111-1111-4111-8111-111111111111';
const NOW = Date.parse('2026-12-29T12:00:00.000Z');

function memory(): FeedbackStore & { rows: FeedbackRow[] } {
  const rows: FeedbackRow[] = [];
  return {
    rows,
    keep: async (userId: string, input: FeedbackInput) => {
      const had = rows.find((r) => r.id === input.id);
      if (had) return had.userId === userId && had.words === input.words ? 'kept' : 'taken';
      rows.push({ ...input, userId, createdAt: new Date(NOW).toISOString(), handledAt: null });
      return 'kept';
    },
    list: async ({ open, limit }) => rows.filter((r) => !open || r.handledAt === null).slice(0, limit),
    handled: async (id, at) => {
      const row = rows.find((r) => r.id === id);
      if (row) row.handledAt = at;
      return Boolean(row);
    },
  };
}

doorSuite({
  method: 'POST', path: '/v2/feedback', bucket: 'write', openToWaitlisted: true,
  validBody: BODY,
  invalid: { body: { ...BODY, words: '   ' } },
  stores: () => ({ feedback: memory() }),
  expect: () => ({}),
});

test('it is kept once under the token\'s person, and the words are never logged', async () => {
  const store = memory();
  const h = await startHarness({ feedback: store });
  const seen: string[] = [];
  const keep = { log: console.log, warn: console.warn, error: console.error };
  for (const k of ['log', 'warn', 'error'] as const) console[k] = (...a: unknown[]) => { seen.push(a.map(String).join(' ')); };
  const post = (body: unknown, as = ME) => fetch(`${h.url}/v2/feedback`, {
    method: 'POST', body: JSON.stringify(body),
    headers: { Authorization: `Bearer ${h.asUser(as)}`, 'Content-Type': 'application/json', 'X-App-Version': '1.0 (42)' },
  });
  try {
    assert.equal((await post(BODY)).status, 200);
    assert.equal((await post(BODY)).status, 200);
    assert.equal(store.rows.length, 1);
    assert.deepEqual([store.rows[0]!.userId, store.rows[0]!.appVersion, store.rows[0]!.screen], [ME, '1.0 (42)', 'first_run']);
    const other = await post({ ...BODY, words: 'something else' });
    assert.equal((await other.json() as { error: { code: string } }).error.code, 'idempotency_mismatch');
    for (const bad of [{ ...BODY, words: 'x'.repeat(1001) }, { ...BODY, screen: 'my divorce' }, { ...BODY, about: 'rant' }, { ...BODY, userId: ME }]) {
      assert.equal((await post(bad)).status, 400);
    }
  } finally {
    Object.assign(console, keep);
    await h.close();
  }
  assert.ok(!seen.join('\n').includes('calendar page'), 'the words reached a log');
});

test('migration 052: checked, gone with the account, and closed to the public key', async () => {
  const db = await freshDatabase({ before: '052_feedback.sql' });
  await db.exec('ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated');
  await applyMigration(db, '052_feedback.sql');
  const user = await insertUser(db);
  await asServiceRole(db, async () => {
    const add = (words: string) => db.query('INSERT INTO feedback (id, user_id, words) VALUES (gen_random_uuid(), $1, $2)', [user, words]);
    await add('hello');
    await assert.rejects(add(''), /check/);
    await assert.rejects(add('x'.repeat(1001)), /check/);
  });
  for (const role of ['anon', 'authenticated']) {
    const r = await db.query<{ ok: boolean }>(`SELECT has_table_privilege($1, 'feedback', 'SELECT, INSERT, UPDATE, DELETE') AS ok`, [role]);
    assert.equal(r.rows[0]?.ok, false);
  }
  await db.query('DELETE FROM users WHERE id = $1', [user]);
  assert.equal((await db.query<{ n: number }>('SELECT COUNT(*)::int AS n FROM feedback')).rows[0]?.n, 0);
  await db.close();
});

test('the admin list needs the secret; a message can be handled and put back', async () => {
  const store = memory();
  await store.keep(ME, { id: String(BODY.id), words: 'hello', about: null, screen: null, appVersion: null });
  const app = express();
  app.use(express.json());
  mountAdmin(app, { secret: 's', publicDir: '.', feedback: { store, now: () => NOW } });
  const server = app.listen(0);
  const base = `http://127.0.0.1:${(server.address() as AddressInfo).port}/admin/feedback`;
  const headers = { 'x-admin-secret': 's', 'Content-Type': 'application/json' };
  const open = async () => (await (await fetch(`${base}?open=1`, { headers })).json() as { data: unknown[] }).data.length;
  const mark = (id: string, handled: unknown) => fetch(`${base}/${id}/handled`, { method: 'POST', headers, body: JSON.stringify({ handled }) });
  try {
    assert.equal((await fetch(base)).status, 403);
    assert.equal(await open(), 1);
    assert.equal((await mark(String(BODY.id), true)).status, 200);
    assert.equal(await open(), 0);
    assert.equal((await mark(String(BODY.id), false)).status, 200);
    assert.equal(await open(), 1);
    assert.equal((await mark('nope', true)).status, 400);
    assert.equal((await mark(String(BODY.id), 'yes')).status, 400);
    assert.equal((await mark(ME, true)).status, 404);
  } finally {
    server.close();
  }
});
