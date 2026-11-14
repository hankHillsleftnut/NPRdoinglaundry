import assert from 'node:assert/strict';
import test from 'node:test';
import { BrainSourceResponse, mapSource, SourceResponse } from '../src/you/source-map.js';
import { supabaseYouStore } from '../src/you/store.js';
import type { BriefDbClient } from '../src/briefs/store.js';

const ID = '00000000-0000-4000-8000-000000000605';
const brain = (source: Record<string, unknown> = {}) => BrainSourceResponse.parse({ source: { kind: 'item', id: ID, title: 'Brain Title', ...source } });
for (const [contentType, via, kindLabel] of [['calendar', 'calendar', 'calendar'], ['healthkit', 'health', 'health'], ['journal_entry', 'journal', 'your note'], ['voice_journal', 'voice', 'voice note'], ['conversation', 'conversation', 'conversation'], ['google_docs', 'document', 'doc'], ['gmail', 'mail', 'mail'], ['unlisted', 'unknown', 'item']] as const) {
  test(`entry via, kind word and title for ${contentType}`, () => {
    // Y.source-names: the title is never the content type; with no stored title and no text it is the kind word
    const bare = mapSource(brain(), 'entry', ID, { contentType });
    assert.deepEqual([bare.source.via, bare.source.kindLabel, bare.source.title, bare.source.body], [via, kindLabel, kindLabel, '']);
    const stored = mapSource(brain({ body: '# Untitled document\n\nfirst real line\nmore' }), 'entry', ID, { contentType, storedTitle: 'Real Title' });
    assert.equal(stored.source.title, 'Real Title');
    const fallback = mapSource(brain({ body: '# Untitled document\n\nfirst real line\nmore' }), 'entry', ID, { contentType, storedTitle: 'Untitled document' });
    assert.equal(fallback.source.title, 'first real line');
    assert.doesNotThrow(() => SourceResponse.parse(stored));
  });
}
test('a first heading that repeats the title leaves the body; the brain\'s own title (a content type) is never shown', () => {
  const result = mapSource(brain({ title: 'google docs', body: '# Packing list\n\n- kettle\n- **books**' }), 'entry', ID, { contentType: 'google_docs', storedTitle: 'Packing list' });
  assert.deepEqual(result.source, { source: { kind: 'entry', id: ID }, via: 'document', title: 'Packing list', kindLabel: 'doc', body: '- kettle\n- **books**' });
});
test('null saved extras and non-dates are omitted; saved title preserves case', () => {
  const result = mapSource(brain({ date: '2026-10-20T10:00:00Z', extra: { url: null, intent: null } }), 'saved', ID);
  assert.deepEqual(result, { source: { source: { kind: 'saved', id: ID }, via: 'saved', title: 'Brain Title', kindLabel: 'saved link', body: '' } });
});
test('saved without a title uses its url and UTF-8 body is preserved', () => {
  const result = mapSource(brain({ title: null, body: 'café ☀', extra: { url: 'https://example.com', intent: 'Later' } }), 'saved', ID);
  assert.equal(result.source.title, 'https://example.com');
  assert.equal(result.source.body, 'café ☀');
  assert.equal(result.source.yourReason, 'Later');
});
test('response schemas reject uncontracted fields at every level', () => {
  const result = mapSource(brain(), 'entry', ID, { contentType: 'calendar' });
  for (const value of [{ ...result, extra: true }, { source: { ...result.source, extra: true } }, { source: { ...result.source, source: { ...result.source.source, extra: true } } }]) assert.equal(SourceResponse.safeParse(value).success, false);
});

test('entry extras never become saved-link fields, and absent dates are omitted', () => {
  const result = mapSource(brain({ extra: { url: 'https://example.com', intent: 'Later' } }), 'entry', ID, { contentType: 'calendar' });
  assert.deepEqual(result.source, { source: { kind: 'entry', id: ID }, via: 'calendar', title: 'calendar', kindLabel: 'calendar', body: '' });
});

test('the store reads only ownership columns and the stored title from the shared source tables', async () => {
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
  assert.deepEqual(calls.splice(0), [['from', 'raw_content'], ['select', 'id,user_id,content_type,title:metadata->>title,subject:metadata->>subject'], ['eq', 'id', ID]]);
  result = { data: null, error: null };
  assert.equal(await store.owner('saved', ID), null);
  assert.deepEqual(calls.splice(0), [['from', 'reference_items'], ['select', 'id,user_id'], ['eq', 'id', ID]]);
  result = { data: null, error: { code: '42P01', message: 'private database words' } };
  await assert.rejects(store.owner('entry', ID), { message: 'source owner lookup failed (42P01)' });
});
