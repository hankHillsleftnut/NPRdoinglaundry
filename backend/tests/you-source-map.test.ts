import assert from 'node:assert/strict';
import test from 'node:test';
import { BrainSourceResponse, mapSource, SourceResponse } from '../src/you/source-map.js';
import { supabaseYouStore } from '../src/you/store.js';
import type { BriefDbClient } from '../src/briefs/store.js';

const ID = '00000000-0000-4000-8000-000000000605';
const brain = (source: Record<string, unknown> = {}) => BrainSourceResponse.parse({ source: { kind: 'item', id: ID, title: 'Brain Title', ...source } });
for (const [contentType, title] of [['calendar', 'calendar'], ['healthkit', 'health'], ['journal_entry', 'journal'], ['voice_journal', 'voice'], ['conversation', 'conversation'], ['unlisted', 'brain title']] as const) {
  test(`entry title for ${contentType}`, () => {
    const result = mapSource(brain(), 'entry', ID, contentType);
    assert.equal(result.source.title, title);
    assert.equal(result.source.body, '');
    assert.doesNotThrow(() => SourceResponse.parse(result));
  });
}
test('null saved extras and non-dates are omitted; saved title preserves case', () => {
  const result = mapSource(brain({ date: '2026-10-20T10:00:00Z', extra: { url: null, intent: null } }), 'saved', ID);
  assert.deepEqual(result, { source: { source: { kind: 'saved', id: ID }, via: 'saved', title: 'Brain Title', body: '' } });
});
test('saved without a title uses its url and UTF-8 body is preserved', () => {
  const result = mapSource(brain({ title: null, body: 'café ☀', extra: { url: 'https://example.com', intent: 'Later' } }), 'saved', ID);
  assert.equal(result.source.title, 'https://example.com');
  assert.equal(result.source.body, 'café ☀');
  assert.equal(result.source.yourReason, 'Later');
});
test('response schemas reject uncontracted fields at every level', () => {
  const result = mapSource(brain(), 'entry', ID, 'calendar');
  for (const value of [{ ...result, extra: true }, { source: { ...result.source, extra: true } }, { source: { ...result.source, source: { ...result.source.source, extra: true } } }]) assert.equal(SourceResponse.safeParse(value).success, false);
});

test('entry extras never become saved-link fields, and absent dates are omitted', () => {
  const result = mapSource(brain({ extra: { url: 'https://example.com', intent: 'Later' } }), 'entry', ID, 'calendar');
  assert.deepEqual(result.source, { source: { kind: 'entry', id: ID }, via: 'calendar', title: 'calendar', body: '' });
});

test('the store reads only ownership columns from the shared source tables', async () => {
  const calls: unknown[][] = [];
  const row = { id: ID, user_id: '11111111-1111-4111-8111-111111111111', content_type: 'calendar' };
  let result: { data: unknown; error: { code: string; message: string } | null } = { data: row, error: null };
  const db = {
    from(table: string) {
      calls.push(['from', table]);
      return { select(columns: string) {
        calls.push(['select', columns]);
        return { eq(column: string, value: unknown) {
          calls.push(['eq', column, value]);
          return { maybeSingle: async () => result };
        } };
      } };
    },
  } as unknown as BriefDbClient;
  const store = supabaseYouStore(db);
  assert.deepEqual(await store.owner('entry', ID), row);
  assert.deepEqual(calls.splice(0), [['from', 'raw_content'], ['select', 'id,user_id,content_type'], ['eq', 'id', ID]]);
  result = { data: null, error: null };
  assert.equal(await store.owner('saved', ID), null);
  assert.deepEqual(calls.splice(0), [['from', 'reference_items'], ['select', 'id,user_id'], ['eq', 'id', ID]]);
  result = { data: null, error: { code: '42P01', message: 'private database words' } };
  await assert.rejects(store.owner('entry', ID), { message: 'source owner lookup failed (42P01)' });
});
