import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { randomUUID } from 'node:crypto';
import test, { before, after } from 'node:test';
import { supabaseImportStore } from '../src/imports/store.js';
import { importState } from '../src/imports/map.js';
import { freshDatabase, insertUser, type PGlite } from './support/database.js';
import { AGENT_INTEGRATION_TABLES_SQL, AGENT_IMPORT_TABLES_SQL } from './support/agent-tables.js';
import { importDb } from './support/import-db.js';
import { startHarness } from './support/harness.js';
import { doorSuite } from './support/door-suite.js';

const fixture = (name: string) => JSON.parse(readFileSync(join(__dirname, '../../docs/team/contracts/fixtures/06', name), 'utf8'));
const body = fixture('import.create.request.json');
const created = fixture('import.create.response.json').data;
const completed = fixture('import.complete.response.json').data;
const ID = created.import.id as string;
const NOW = Date.parse(created.import.expiresAt) - 2 * 60 * 60 * 1000;
const digest = 'ab'.repeat(32);
const paths: string[] = [];
let db: PGlite;
before(async () => { db = await freshDatabase(); await db.exec(AGENT_INTEGRATION_TABLES_SQL + AGENT_IMPORT_TABLES_SQL); });
after(async () => { await db?.close(); });
const store = () => supabaseImportStore(importDb(db), async (path) => { paths.push(path); return created.import.uploadUrl; });
const row = async (id = ID) => (await db.query<Record<string, unknown>>('SELECT * FROM integration_imports WHERE id=$1', [id])).rows[0]!;

async function scene(options: Parameters<typeof startHarness>[0] = {}) {
  const user = await insertUser(db);
  const h = await startHarness({ imports: store(), now: NOW, ...options });
  const auth = { Authorization: `Bearer ${h.asUser(user)}` };
  const create = (value = body, id: string = randomUUID()) => h.request('POST', '/v2/imports', value, { ...auth, 'Idempotency-Key': id });
  return { h, user, auth, create };
}

test('create fixture, idempotent replay, changed body and missing key', async () => {
  const { h, user, auth, create } = await scene();
  try {
    const first = await create(body, ID);
    assert.equal(first.status, 201);
    assert.deepEqual((first.body as any).data, created);
    assert.equal((await row()).status, 'awaiting_upload');
    assert.equal((await row()).storage_path, `${user}/chatgpt/${ID}.zip`);
    assert.equal(paths.at(-1), `${user}/chatgpt/${ID}.zip`);
    assert.deepEqual((await db.query('SELECT provider_id,collection_mode,status FROM integration_connections WHERE user_id=$1', [user])).rows, [{ provider_id: 'chatgpt', collection_mode: 'data_export', status: 'connected' }]);
    assert.equal((await create(body, ID)).status, 200);
    for (const changed of [{ byteSize: body.byteSize + 1 }, { filename: 'changed.zip' }, { contentType: 'text/plain' }, { sourceId: 'youtube' }]) {
      const result = await create({ ...body, ...changed }, ID);
      assert.equal(result.status, 409);
      assert.equal((result.body as any).error.code, 'idempotency_mismatch');
    }
    assert.equal((await db.query('SELECT id FROM integration_imports WHERE user_id=$1', [user])).rows.length, 1);
    assert.equal((await h.request('POST', '/v2/imports', body, auth)).status, 400);
    assert.equal((await h.request('POST', '/v2/imports', body, { Authorization: `Bearer ${h.asUser(await insertUser(db))}`, 'Idempotency-Key': ID })).status, 409);
  } finally { await h.close(); }
});

test('invalid inputs and ineligible providers write nothing', async () => {
  const { h, user, create } = await scene();
  try {
    for (const sourceId of ['google_calendar', 'screen_time', 'nope']) assert.equal((await create({ ...body, sourceId })).status, 404);
    for (const bad of [{ byteSize: 0 }, { byteSize: 2147483648 }, { filename: 'export.exe' }, { userId: user }]) assert.equal((await create({ ...body, ...bad })).status, 400);
    assert.equal((await db.query('SELECT id FROM integration_connections WHERE user_id=$1', [user])).rows.length, 0);
  } finally { await h.close(); }
});

test('youtube accepts Takeout and preserves an existing OAuth mode', async () => {
  const { h, user, create } = await scene();
  try {
    await db.query("INSERT INTO integration_connections(user_id,provider_id,collection_mode) VALUES ($1,'youtube','oauth_api')", [user]);
    assert.equal((await create({ ...body, sourceId: 'youtube', filename: 'takeout.zip' })).status, 201);
    assert.equal((await db.query<{ collection_mode: string }>('SELECT collection_mode FROM integration_connections WHERE user_id=$1', [user])).rows[0]!.collection_mode, 'oauth_api');
  } finally { await h.close(); }
});

test('complete checks ownership, persists before queue, and deduplicates archives', async () => {
  const { h, user, auth, create } = await scene();
  const id = randomUUID();
  try {
    await create(body, id);
    h.setAgent({ 'POST /integrations/queue-import': async (value) => {
      assert.deepEqual(value, { userId: user, providerId: 'chatgpt', importId: id, idempotencyKey: `archive:${id}` });
      assert.equal((await row(id)).status, 'uploaded');
      assert.equal((await row(id)).sha256, digest);
      return { status: 202 };
    } });
    const path = `/v2/imports/${id}/complete`;
    assert.equal((await h.request('POST', path, { sha256: digest }, { Authorization: `Bearer ${h.asUser(await insertUser(db))}` })).status, 404);
    assert.equal((await h.request('POST', path, { sha256: digest, userId: user }, auth)).status, 400);
    assert.equal(h.agentCalls.length, 0);
    assert.equal((await row(id)).status, 'awaiting_upload');
    const result = await h.request('POST', path, { sha256: digest.toUpperCase() }, auth);
    assert.deepEqual((result.body as any).data, { import: { ...completed.import, id } });
    assert.equal((await row(id)).status, 'uploaded');
    const second = randomUUID();
    await create(body, second);
    assert.deepEqual((await h.request('POST', `/v2/imports/${second}/complete`, { sha256: digest }, auth)).body, { success: true, data: { import: { id, state: 'reading' } } });
    assert.equal(h.agentCalls.length, 1);
    for (const status of ['queued', 'processing', 'completed', 'failed']) {
      await db.query('UPDATE integration_imports SET status=$1 WHERE id=$2', [status, id]);
      assert.equal((await h.request('POST', path, { sha256: digest }, auth)).status, 200);
      assert.equal(h.agentCalls.length, 1);
    }
  } finally { await h.close(); }
});

test('brain failures retain uploaded and retry the same queue key', async () => {
  let timeout: (() => void) | undefined;
  const { h, auth, create } = await scene({ agentTimer: (fire) => { timeout = fire; return () => {}; } });
  const id = randomUUID();
  try {
    await create(body, id);
    const path = `/v2/imports/${id}/complete`;
    h.setAgent({ 'POST /integrations/queue-import': () => ({ status: 500, body: { error: 'SENTINEL-ERR' } }) });
    assert.equal((await h.request('POST', path, { sha256: digest }, auth)).status, 502);
    assert.equal((await row(id)).status, 'uploaded');
    h.setAgent({ 'POST /integrations/queue-import': () => { timeout!(); return 'hang'; } });
    assert.equal((await h.request('POST', path, { sha256: digest }, auth)).status, 504);
    assert.equal((await row(id)).status, 'uploaded');
    h.setAgent({ 'POST /integrations/queue-import': () => ({ status: 202 }) });
    assert.equal((await h.request('POST', path, { sha256: digest }, auth)).status, 200);
    assert.equal(h.agentCalls.length, 3);
    assert.ok(h.agentCalls.every((c) => (c.body as any).idempotencyKey === `archive:${id}`));
  } finally { await h.close(); }
});

test('GET all states, unknown count, ownership and no content in logs or errors', async () => {
  const { h, auth, create } = await scene();
  const id = randomUUID();
  try {
    await create({ ...body, filename: 'SENTINEL-NAME.zip' }, id);
    await db.exec('ALTER TABLE integration_imports DROP CONSTRAINT IF EXISTS integration_imports_status_check');
    for (const status of ['awaiting_upload', 'uploaded', 'queued', 'processing', 'completed', 'failed', 'deleted', 'future']) {
      await db.query("UPDATE integration_imports SET status=$1,error_message='SENTINEL-ERR' WHERE id=$2", [status, id]);
      const result = await h.request('GET', `/v2/imports/${id}`, undefined, auth);
      assert.deepEqual((result.body as any).data, { import: { id, state: importState(status) } });
      assert.equal(JSON.parse(h.logLines.at(-1)!).unknownStatus, importState(status) === 'unknown' ? 1 : 0);
      assert.doesNotMatch(JSON.stringify(result.body), /SENTINEL/);
    }
    assert.equal((await h.request('GET', `/v2/imports/${id}`, undefined, { Authorization: `Bearer ${h.asUser(await insertUser(db))}` })).status, 404);
    assert.equal((await h.request('GET', `/v2/imports/${randomUUID()}`, undefined, auth)).status, 404);
    assert.doesNotMatch(h.logLines.join('\n'), /SENTINEL|example\.invalid|integration-imports|abababab/);
  } finally { await h.close(); }
});

for (const operation of ['create', 'complete', 'get'] as const) {
  const id = '33333333-3333-4333-8333-333333333333';
  doorSuite({
    method: operation === 'get' ? 'GET' : 'POST',
    path: operation === 'create' ? '/v2/imports' : `/v2/imports/${id}${operation === 'complete' ? '/complete' : ''}`,
    bucket: operation === 'get' ? 'read' : 'write', now: NOW,
    headers: { 'Idempotency-Key': id },
    validBody: operation === 'create' ? body : operation === 'complete' ? { sha256: digest } : undefined,
    invalid: operation === 'get' ? { query: 'userId=other' } : { body: { userId: 'other' } },
    stores: () => ({ imports: store() }),
    setup: async (_h, user) => {
      await db.query('INSERT INTO users(id,apple_user_id) VALUES ($1,$2) ON CONFLICT DO NOTHING', [user, `imports-${user}`]);
      await db.query('DELETE FROM integration_imports WHERE id=$1', [id]);
      await store().create(user, id, body);
    },
    ...(operation === 'complete' ? { agent: { route: 'POST /integrations/queue-import', ok: () => ({ status: 202 }) } } : {}),
    ...(operation !== 'create' ? { otherUsersThing: async (_h: unknown, other: string) => {
      await db.query('INSERT INTO users(id,apple_user_id) VALUES ($1,$2) ON CONFLICT DO NOTHING', [other, `imports-${other}`]);
      const otherId = randomUUID();
      await store().create(other, otherId, body);
      return `/v2/imports/${otherId}${operation === 'complete' ? '/complete' : ''}`;
    } } : {}),
    expect: () => operation === 'create' ? { import: { ...created.import, id } } : { import: { id, state: operation === 'get' ? 'waiting' : 'reading' } },
  });
}
