import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { DOOR_LOG_FIELDS } from '../src/utils/log.js';
import type { YouStore } from '../src/you/store.js';
import { doorSuite } from './support/door-suite.js';
import { startHarness, type Harness } from './support/harness.js';

const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const ENTRY = '00000000-0000-4000-8000-000000000605';
const SAVED = '00000000-0000-4000-8000-000000000901';
const OTHERS = '00000000-0000-4000-8000-000000000999';
const fixture = (file: string) => JSON.parse(readFileSync(join(__dirname, '../../docs/team/contracts/fixtures/05', file), 'utf8')) as { data: unknown };
const path = (kind = 'entry', id = ENTRY) => `/v2/you/sources/${kind}/${id}`;
const brainPath = (kind = 'item', id = ENTRY) => `GET /search/${USER}/source/${kind}/${id}`;
const record = { kind: 'item', id: ENTRY, date: '2026-10-20', title: 'calendar', body: 'board prep until 8' };
const saved = { kind: 'saved', id: SAVED, date: '2026-10-03', title: "a beginner's half marathon plan", body: 'twelve weeks, three runs a week.', extra: { url: 'https://example.com/half-plan', intent: 'for march' } };
function memoryYou(contentType = 'calendar'): YouStore {
  return {
    async owner(kind, id) {
      if (id === OTHERS) return { id, user_id: OTHER, content_type: 'calendar' };
      if ((kind === 'entry' && id === ENTRY) || (kind === 'saved' && id === SAVED)) return { id, user_id: USER, content_type: contentType };
      return null;
    },
    async contentTypes() { return new Map(); },
  };
}
async function withDoor(fn: (h: Harness, auth: Record<string, string>) => Promise<void>, contentType = 'calendar') {
  const h = await startHarness({ you: memoryYou(contentType), agentRoutes: {
    [brainPath()]: () => ({ status: 200, body: { source: record } }),
    [brainPath('saved', SAVED)]: () => ({ status: 200, body: { source: saved } }),
  } });
  try { await fn(h, { Authorization: `Bearer ${h.asUser(USER)}` }); }
  finally { await h.close(); }
}
const code = (body: unknown) => (body as { error: { code: string } }).error.code;

for (const [kind, id, file] of [['entry', ENTRY, 'source.record.json'], ['saved', SAVED, 'source.saved.json']] as const) {
  test(`${kind} matches the source fixture`, () => withDoor(async (h, auth) => {
    const res = await h.request('GET', path(kind, id), undefined, auth);
    assert.equal(res.status, 200);
    assert.deepEqual(res.body, { success: true, data: fixture(file).data });
    assert.equal(h.agentCalls[0]!.path, brainPath(kind === 'entry' ? 'item' : 'saved', id).slice(4));
  }));
}
test('ownership and strict validation refuse requests before the brain', () => withDoor(async (h, auth) => {
  for (const id of [OTHERS, '00000000-0000-4000-8000-000000000998']) {
    const res = await h.request('GET', path('entry', id), undefined, auth);
    assert.equal(res.status, 404);
    assert.equal(code(res.body), 'not_found');
  }
  for (const url of [path('fact'), path('entry', 'bad-id'), `${path()}?userId=${OTHER}`]) {
    const res = await h.request('GET', url, undefined, auth);
    assert.equal(res.status, 400);
    assert.equal(code(res.body), 'invalid_request');
  }
  assert.deepEqual(h.agentCalls, []);
}));
for (const [contentType, via] of [['journal_entry', 'journal'], ['voice_recording', 'voice'], ['conversation', 'conversation'], ['unlisted', 'unknown']] as const) {
  test(`${contentType} is answered with its via and counts only in logs`, () => withDoor(async (h, auth) => {
    const res = await h.request('GET', path(), undefined, auth);
    assert.equal(res.status, 200);
    const source = (res.body as { data: { source: { via: string; title: string } } }).data.source;
    assert.equal(source.via, via);
    // Y.source-names: the real first line, never the via word or the brain's content-type title
    assert.equal(source.title, record.body);
    await h.request('GET', path('saved', SAVED), undefined, auth);
    const line = JSON.parse(h.logLines.find((l) => l.includes('you.source'))!);
    assert.equal(line.sizeBytes, Buffer.byteLength(record.body));
    assert.equal(line.dropped, via === 'unknown' ? 1 : undefined);
    for (const log of h.logLines) {
      for (const key of Object.keys(JSON.parse(log))) assert.ok((DOOR_LOG_FIELDS as readonly string[]).includes(key));
      for (const text of [record.body, saved.title, saved.body, saved.extra.url, saved.extra.intent, ENTRY, SAVED]) assert.equal(log.includes(text), false);
    }
  }, contentType));
}
test('malformed brain responses are internal without leaking content', () => withDoor(async (h, auth) => {
  h.setAgent({ [brainPath()]: () => ({ status: 200, body: { source: { body: 'private brain words' } } }) });
  const res = await h.request('GET', path(), undefined, auth);
  assert.equal(res.status, 500);
  assert.equal(code(res.body), 'internal');
  assert.equal(JSON.stringify([res.body, h.logLines]).includes('private brain words'), false);
}));

test('sizeBytes counts UTF-8 bytes rather than characters', () => withDoor(async (h, auth) => {
  const body = 'café ☀';
  h.setAgent({ [brainPath()]: () => ({ status: 200, body: { source: { ...record, body } } }) });
  const res = await h.request('GET', path(), undefined, auth);
  assert.equal(res.status, 200);
  assert.equal(JSON.parse(h.logLines[0]!).sizeBytes, Buffer.byteLength(body));
  assert.equal(h.logLines.join('').includes(body), false);
}));

doorSuite({
  method: 'GET', path: path(), bucket: 'read',
  invalid: { query: 'extra=1' },
  stores: () => ({ you: memoryYou() }),
  otherUsersThing: () => path('entry', OTHERS),
  pathFor: (userId) => path('entry', userId === USER ? ENTRY : OTHERS),
  agent: { route: brainPath(), ok: () => ({ status: 200, body: { source: record } }) },
  expect: () => fixture('source.record.json').data,
});
