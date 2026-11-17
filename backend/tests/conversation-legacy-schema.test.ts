/**
 * BE.conversation against the brain's schema as it is today: `conversation_turns`
 * exactly as retrospect-agent migration 150 made it, with none of the later
 * client-key marker columns (`client_turn_id`, `reply_state`, `reply_turn_id`)
 * and no entry link (`raw_content_id`). The door must recover a lost send the
 * 150 way (text and time) and never answer `internal` because a column is
 * missing (PR #408 review).
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test, { before } from 'node:test';
import { startHarness, type Harness } from './support/harness.js';
import { asServiceRole, freshDatabase, type PGlite } from './support/database.js';
import { createAgentConversationTables, insertTurn, pgliteConversation } from './support/pglite-conversation.js';
import { supabaseConversationStore } from '../src/conversation/store.js';

const FIXTURES = join(__dirname, '..', '..', 'docs', 'team', 'contracts', 'fixtures', '02');
const request = JSON.parse(readFileSync(join(FIXTURES, 'conversation.request.json'), 'utf8')) as { text: string; clientTurnId: string; createdAt: string };
const silent = JSON.parse(readFileSync(join(FIXTURES, 'conversation.response.silent.json'), 'utf8')) as unknown;

const USER = '11111111-1111-4111-8111-111111111111';
const ENTRY = '00000000-0000-4000-8000-000000000101';
const MARKER_COLUMNS = ['reply_turn_id', 'reply_state', 'client_turn_id', 'raw_content_id'];

let db: PGlite;
before(async () => {
  db = await freshDatabase();
  await createAgentConversationTables(db);
  await db.exec(`ALTER TABLE conversation_turns ${MARKER_COLUMNS.map((c) => `DROP COLUMN ${c}`).join(', ')}`);
  await db.query(`INSERT INTO users (id, apple_user_id, access) VALUES ($1, $2, 'member')`, [USER, `apple-${USER}`]);
});
const store = () => supabaseConversationStore(pgliteConversation(db, (fn) => asServiceRole(db, fn)));

const quickTimer = (fire: () => void, ms: number) => {
  const t = setTimeout(fire, Math.min(ms, 1500));
  return () => clearTimeout(t);
};
const brainReply = () => ({ status: 200, body: { intent: 'chat', reply: 'a fresh reply', used: [], cut: [] } });
const code = (body: unknown) => (body as { error?: { code?: string } }).error?.code;
const brainCalls = (h: Harness) => h.agentCalls.filter((c) => c.path === '/conversation');
const at = (h: Harness, plusMs = 0) => new Date(h.clock.now + plusMs).toISOString();
const send = (h: Harness, body: Record<string, unknown> = request) =>
  h.request('POST', '/v2/conversation', body, { Authorization: `Bearer ${h.asUser(USER)}`, 'Idempotency-Key': body.clientTurnId as string });

async function withDoor(fn: (h: Harness) => Promise<void>): Promise<void> {
  await db.exec('DELETE FROM conversation_sends; DELETE FROM conversation_turns;');
  const h = await startHarness({ conversation: store(), agentTimer: quickTimer });
  try {
    await fn(h);
  } finally {
    await h.close();
  }
}

test('the schema under test has no marker columns', async () => {
  const columns = (await db.query<{ column_name: string }>(`SELECT column_name FROM information_schema.columns WHERE table_name = 'conversation_turns'`)).rows.map((r) => r.column_name).sort();
  assert.deepEqual(columns, ['created_at', 'id', 'role', 'text', 'used', 'user_id']);
});

for (const entryId of [undefined, ENTRY]) {
  test(`no marker columns: a timeout after the words were saved is answered from the turns, zero more calls${entryId ? ' (entry-linked send)' : ''}`, () => withDoor(async (h) => {
    h.setAgent({ 'POST /conversation': async () => {
      await insertTurn(db, { userId: USER, role: 'person', text: request.text, at: at(h) });
      await insertTurn(db, { userId: USER, role: 'companion', text: 'it comes before the day.', at: at(h, 1) });
      return 'hang' as const;
    } });
    const body = { ...request, ...(entryId ? { entryId } : {}) };
    assert.equal((await send(h, body)).status, 504);
    h.clock.now += 90_000;
    const retry = await send(h, body);
    assert.equal(retry.status, 200, `not ${code(retry.body)}`);
    assert.deepEqual((retry.body as { data: unknown }).data, { reply: { text: 'it comes before the day.', intent: 'chat', used: [] } });
    assert.equal(brainCalls(h).length, 1);
    assert.deepEqual((await send(h, body)).body, retry.body, 'and it is done');
  }));
}

test('no marker columns: the words landed with no reply is a silent reply once the brain can no longer be writing; nothing landed is one more brain call', () => withDoor(async (h) => {
  h.setAgent({ 'POST /conversation': async () => { await insertTurn(db, { userId: USER, role: 'person', text: request.text, at: at(h) }); return 'hang' as const; } });
  assert.equal((await send(h)).status, 504);
  h.clock.now += 90_000;
  // B93: at 90 s the brain may still be writing (its limit is 240 s): not silent yet, and not asked again.
  assert.equal(code((await send(h)).body), 'upstream_timeout');
  h.clock.now += 210_000;
  assert.deepEqual((await send(h)).body, silent);
  assert.equal(brainCalls(h).length, 1);

  const other = { ...request, clientTurnId: '00000000-0000-4000-8000-000000000a02', text: 'words that never landed' };
  h.setAgent({ 'POST /conversation': () => 'hang' });
  assert.equal((await send(h, other)).status, 504);
  h.clock.now += 90_000;
  h.setAgent({ 'POST /conversation': brainReply });
  const retry = await send(h, other);
  assert.equal(retry.status, 200, `not ${code(retry.body)}`);
  assert.equal(brainCalls(h).length, 3);
}));

test('no marker columns: a connection that never opened forgets the attempt, and one that landed keeps it', () => withDoor(async (h) => {
  h.setAgent({ 'POST /conversation': () => 'drop' });
  const down = await send(h);
  assert.equal(code(down.body), 'upstream_unavailable');
  assert.equal((await db.query('SELECT 1 FROM conversation_sends')).rows.length, 0, 'nothing landed: the retry may call again');
  h.setAgent({ 'POST /conversation': async () => { await insertTurn(db, { userId: USER, role: 'person', text: request.text, at: at(h) }); return 'drop' as const; } });
  assert.equal(code((await send(h)).body), 'upstream_unavailable');
  assert.equal((await db.query(`SELECT 1 FROM conversation_sends WHERE state = 'pending'`)).rows.length, 1, 'the words landed: resolved from the database');
}));

test('no marker columns: findLanded reads the 150 way; any other database error still throws', async () => {
  await db.exec('DELETE FROM conversation_turns;');
  const input = { userId: USER, clientTurnId: request.clientTurnId, text: request.text, sinceIso: '2026-10-21T00:00:00.000Z' };
  assert.deepEqual(await store().findLanded(input), { landed: false });
  await insertTurn(db, { userId: USER, role: 'person', text: request.text, at: '2026-10-21T13:00:00.000Z' });
  assert.deepEqual(await store().findLanded(input), { landed: true, state: 'complete', companion: null });
  const denied = supabaseConversationStore(pgliteConversation(db, (fn) => fn()));
  await db.exec('SET ROLE anon');
  try {
    await assert.rejects(denied.findLanded(input), /conversation_turns lookup failed \(42501\)/);
  } finally {
    await db.exec('RESET ROLE');
  }
});
