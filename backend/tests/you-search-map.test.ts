/** BE5.ask, the pure side: sentence splitting, caps, vias and matchesIn (src/you/search-map.ts). */
import assert from 'node:assert/strict';
import test from 'node:test';
import { BRAIN_COULD_NOT_WRITE, BRAIN_NOT_ANSWERED, BRAIN_NOTHING_FOUND, BrainSearch, mapSearch, matchesIn } from '../src/you/search-map.js';
import { searchReplay, SearchReplay } from '../src/you/search-replay.js';
import type { Search } from '../src/you/search-map.js';

const KEY = '00000000-0000-4000-8000-000000000801';
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const src = (n: number, kind = 'item', snippet = 'x') => ({ n, kind, id: id(n), date: '2026-10-20', snippet });
const run = (summary: string, sources: ReturnType<typeof src>[], over: Partial<{ abstained: boolean; query: string; types: Map<string, string | null> }> = {}) =>
  mapSearch(BrainSearch.parse({ summary, abstained: over.abstained ?? false, sources }), { clientSearchId: KEY, query: over.query ?? 'q', contentTypes: over.types ?? new Map() });

test('sentences: trailing and mid citations come out as text and cites', () => {
  const { search } = run('first one[1][2]. second [3] goes on. third.', [src(1), src(2), src(3)]);
  assert.deepEqual(search.sentences, [
    { text: 'first one.', cites: [1, 2], sure: 'unknown' },
    { text: 'second goes on.', cites: [3], sure: 'unknown' },
    { text: 'third.', cites: [], sure: 'unknown' },
  ]);
  assert.equal(search.guessCount, 0);
  assert.equal(search.abstain, null);
});

test('sentences: duplicate numbers collapse; a number with no source is dropped from cites', () => {
  const { search } = run('a thing[1][1][9].', [src(1)]);
  assert.deepEqual(search.sentences[0], { text: 'a thing.', cites: [1], sure: 'unknown' });
});

test('sentences: at most five; extras are dropped and counted', () => {
  const { search, counts } = run('a[1]. b[1]. c[1]. d[1]. e[1]. f[1]. g[1].', [src(1)]);
  assert.equal(search.sentences.length, 5);
  assert.equal(counts.droppedSentences, 2);
  assert.equal(counts.unknownVia, 1); // the entry has no content type
  assert.equal(counts.dropped, 3);
  assert.equal(counts.sentences, 5);
  assert.equal(counts.outcome, 'found');
});

test('abstain: the three brain strings, any other text, and no sentences at all', () => {
  const s1 = src(1);
  assert.deepEqual(run(BRAIN_NOTHING_FOUND, [], { abstained: true }).search.abstain, { reason: 'nothingFound' });
  assert.deepEqual(run(BRAIN_COULD_NOT_WRITE, [s1], { abstained: true }).search.abstain, { reason: 'couldNotWrite' });
  assert.deepEqual(run(BRAIN_NOT_ANSWERED, [s1], { abstained: true }).search.abstain, { reason: 'notAnswered' });
  assert.deepEqual(run('Odd words.', [s1], { abstained: true }).search.abstain, { reason: 'ownWordsOnly', why: 'odd words.' });
  assert.deepEqual(run('Odd words.', [], { abstained: true }).search.abstain, { reason: 'nothingFound' });
  const none = run('', [s1]);
  assert.equal(none.search.outcome, 'abstained');
  assert.deepEqual(none.search.abstain, { reason: 'notAnswered' });
});

test('sources: kinds, vias through viaFor, unknowns counted, cap of 15, snippet cut, date only as YYYY-MM-DD', () => {
  const types = new Map<string, string | null>([[id(1), 'voice_recording'], [id(2), 'something_new']]);
  const rows = [src(1), src(2), src(3, 'fact'), src(4, 'answer'), src(5, 'saved'), src(6, 'weird'), { ...src(7), snippet: 'y'.repeat(500), date: '2026-10-20T10:00:00Z' }];
  const { search, counts } = run('x[1].', rows, { types });
  assert.deepEqual(search.sources.map((s) => [s.source.kind, s.via]), [
    ['entry', 'voice'], ['entry', 'unknown'], ['fact', 'other'], ['answer', 'other'], ['saved', 'saved'], ['unknown', 'unknown'], ['entry', 'unknown'],
  ]);
  assert.equal(counts.unknownSourceKinds, 1);
  assert.equal(counts.unknownVia, 2);
  assert.equal(counts.dropped, 3);
  assert.equal(search.sources[6]!.snippet.length, 400);
  assert.equal('date' in search.sources[6]!, false);
  const many = run('x.', Array.from({ length: 20 }, (_, i) => src(i + 1)));
  assert.equal(many.search.sources.length, 15);
});

test('matchesIn: case, diacritics, short words, all occurrences, UTF-16 offsets, overlaps', () => {
  assert.deepEqual(matchesIn('Cafe and CAFÉ', 'café'), [{ start: 0, length: 4 }, { start: 9, length: 4 }]);
  assert.deepEqual(matchesIn('go to it', 'go to it'), []);
  assert.deepEqual(matchesIn('😀 running', 'running'), [{ start: 3, length: 7 }]);
  assert.deepEqual(matchesIn('runs running', 'run running'), [{ start: 0, length: 3 }, { start: 5, length: 7 }, { start: 5, length: 3 }]);
});

test('replay: ten minutes, twenty keys per user, oldest dropped', () => {
  const r = new SearchReplay();
  const s = { id: KEY } as unknown as Search;
  for (let i = 0; i < 21; i++) r.set('u', `k${i}`, s, 1000 + i);
  assert.equal(r.get('u', 'k0', 2000), undefined);
  assert.equal(r.get('u', 'k1', 2000), s);
  assert.equal(r.get('u', 'k1', 1000 + 10 * 60 * 1000 + 1), undefined);
  assert.equal(r.get('other', 'k5', 2000), undefined);
  searchReplay.clear();
});
