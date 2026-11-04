import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import test, { before, after } from 'node:test';
import { Router, type Request, type Response, type RequestHandler } from 'express';
import { createDoorKit, type DoorFactory } from '../src/doors/door.js';
import { AgentCallError } from '../src/doors/errors.js';
import { MemoryLimiter } from '../src/doors/limits.js';
import { mountImportDoors } from '../src/imports/doors.js';
import { supabaseImportStore } from '../src/imports/store.js';
import { freshDatabase, insertUser, type PGlite } from './support/database.js';
import { AGENT_IMPORT_TABLES_SQL, AGENT_INTEGRATION_TABLES_SQL } from './support/agent-tables.js';
import { importDb } from './support/import-db.js';

let db: PGlite;
before(async () => { db = await freshDatabase(); await db.exec(AGENT_INTEGRATION_TABLES_SQL + AGENT_IMPORT_TABLES_SQL); });
after(async () => { await db?.close(); });
const input = { sourceId: 'chatgpt', filename: 'SENTINEL-NAME.zip', contentType: 'application/zip', byteSize: 42 };

/** Exercise real door validation, ownership, store and error mapping without opening a socket. */
test('imports persist safely through replay, duplicate archive and queue failure', async () => {
  const user = await insertUser(db);
  const other = await insertUser(db);
  const signed: string[] = [];
  const imports = supabaseImportStore(importDb(db), async (path) => { signed.push(path); return 'https://example.invalid/SENTINEL-URL'; });
  const calls: unknown[] = [];
  const lines: unknown[] = [];
  let failure: AgentCallError | null = null;
  const handlers = new Map<string, RequestHandler>();
  const now = Date.parse('2026-10-21T08:00:00.000Z');
  const kit = createDoorKit({
    agent: {
      get: async () => { throw new Error('unexpected get'); },
      put: async () => { throw new Error('unexpected put'); },
      post: async <T>(path: string, body: unknown, options: unknown): Promise<T> => {
        assert.equal(path, '/integrations/queue-import');
        assert.deepEqual(options, { timeoutMs: 30_000, retry: 'none' });
        calls.push(body);
        const id = (body as { importId: string }).importId;
        assert.equal((await imports.find(user, id))!.status, 'uploaded');
        if (failure) throw failure;
        return {} as T;
      },
    },
    limiter: new MemoryLimiter(), versions: { minVersion: '1.0 (1)', requireVersion: false },
    log: { door: (line) => lines.push(line) }, now: () => now,
    reportBug: () => {},
  });
  const capture: DoorFactory = (spec) => { const handler = kit(spec); handlers.set(spec.name, handler); return handler; };
  mountImportDoors(Router(), capture, { imports });
  const send = (name: string, body: unknown, id?: string, userId = user, key?: string) => new Promise<{ status: number; body: any }>((resolve) => {
    let status = 200;
    const req = { user: { id: userId }, method: name === 'get' ? 'GET' : 'POST', body, params: id ? { id } : {}, query: {}, header: (field: string) => field === 'Idempotency-Key' ? key : undefined } as unknown as Request;
    const res = { headersSent: false, status(code: number) { status = code; return res; }, json(value: unknown) { resolve({ status, body: value }); return res; }, setHeader() {} } as unknown as Response;
    handlers.get(`imports.${name}`)!(req, res, () => { throw new Error('unexpected next'); });
  });
  const id = randomUUID();
  const created = await send('create', input, undefined, user, id);
  assert.equal(created.status, 201);
  assert.equal(created.body.data.import.expiresAt, '2026-10-21T10:00:00.000Z');
  assert.equal(signed[0], `${user}/chatgpt/${id}.zip`);
  assert.equal((await send('create', input, undefined, user, id)).status, 200);
  assert.equal(signed.length, 2);
  assert.equal((await send('create', { ...input, byteSize: 43 }, undefined, user, id)).status, 409);
  assert.equal((await send('create', input)).status, 400);
  for (const sourceId of ['screen_time', 'google_calendar', 'nope']) assert.equal((await send('create', { ...input, sourceId }, undefined, user, randomUUID())).status, 404);
  for (const bad of [{ byteSize: 0 }, { byteSize: 2147483648 }, { filename: 'bad.exe' }, { userId: other }]) assert.equal((await send('create', { ...input, ...bad }, undefined, user, randomUUID())).status, 400);
  const digest = 'ab'.repeat(32);
  assert.equal((await send('complete', { sha256: digest }, id, other)).status, 404);
  assert.equal((await send('complete', { sha256: digest, userId: other }, id)).status, 400);
  assert.equal(calls.length, 0);
  failure = new AgentCallError({ kind: 'http', status: 500 });
  assert.equal((await send('complete', { sha256: digest }, id)).status, 502);
  assert.equal((await imports.find(user, id))!.status, 'uploaded');
  failure = new AgentCallError({ kind: 'timeout' });
  assert.equal((await send('complete', { sha256: digest }, id)).status, 504);
  failure = null;
  assert.deepEqual((await send('complete', { sha256: digest.toUpperCase() }, id)).body.data, { import: { id, state: 'reading' } });
  assert.equal(calls.length, 3);
  assert.deepEqual(calls[0], { userId: user, providerId: 'chatgpt', importId: id, idempotencyKey: `archive:${id}` });
  assert.deepEqual(calls[0], calls[2]);
  const second = randomUUID();
  await send('create', input, undefined, user, second);
  assert.deepEqual((await send('complete', { sha256: digest }, second)).body.data, { import: { id, state: 'reading' } });
  assert.equal(calls.length, 3);
  assert.equal((await imports.find(user, second))!.status, 'awaiting_upload');
  for (const [status, state] of Object.entries({ queued: 'reading', processing: 'reading', completed: 'read', failed: 'failed', deleted: 'unknown' })) {
    await db.query("UPDATE integration_imports SET status=$1,error_message='SENTINEL-ERR' WHERE id=$2", [status, id]);
    const result = await send('get', undefined, id);
    assert.deepEqual(result.body.data, { import: { id, state } });
    assert.doesNotMatch(JSON.stringify(result.body), /SENTINEL/);
    assert.equal((await send('complete', { sha256: digest }, id)).status, 200);
    assert.equal(calls.length, 3);
  }
  assert.equal((lines.at(-1) as { unknownStatus: number }).unknownStatus, 1);
  assert.equal((await send('get', undefined, id, other)).status, 404);
  assert.doesNotMatch(JSON.stringify(lines), /SENTINEL|example\.invalid|integration-imports|abababab/);
  assert.equal((await db.query('SELECT id FROM integration_imports WHERE user_id=$1', [user])).rows.length, 2);
});

test('concurrent creates share one row and preserve existing connection modes', async () => {
  const user = await insertUser(db);
  const store = supabaseImportStore(importDb(db), async () => 'https://example.invalid/upload');
  await db.query("INSERT INTO integration_connections(user_id,provider_id,collection_mode) VALUES ($1,'youtube','oauth_api')", [user]);
  const id = randomUUID();
  const results = await Promise.all([store.create(user, id, { ...input, sourceId: 'youtube' }), store.create(user, id, { ...input, sourceId: 'youtube' })]);
  assert.deepEqual(results.map((r) => r.replayed).sort(), [false, true]);
  assert.equal((await db.query<{ collection_mode: string }>('SELECT collection_mode FROM integration_connections WHERE user_id=$1', [user])).rows[0]!.collection_mode, 'oauth_api');
  const other = await insertUser(db);
  await assert.rejects(store.create(other, id, input), { code: 'idempotency_mismatch' });
});
