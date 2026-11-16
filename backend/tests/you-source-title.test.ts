/** Y.source-names (change 22, F102), the pure side: a source's title and kind word (src/you/source-title.ts). */
import assert from 'node:assert/strict';
import test from 'node:test';
import { bodyWithoutTitle, firstMeaningfulLine, kindLabelFor, MAX_TITLE_CHARS, plainLine, titleFor, UNKNOWN_KIND_LABEL } from '../src/you/source-title.js';
import { BrainFound, BrainSearch, FoundResponse, mapFound, mapSearch, SearchBody, SearchResponse } from '../src/you/search-map.js';

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const KEY = '00000000-0000-4000-8000-000000000801';

test('the reported row: a Google Doc is "doc" with its real title, never "unknown · # Untitled document"', () => {
  const brain = BrainSearch.parse({ summary: 'x[1].', sources: [
    { n: 1, kind: 'item', id: id(1), date: '2024-03-02', snippet: '# Untitled document\n\nTenancy agreement, 22 Linden Street\n\nThis agreement is made…' },
    { n: 2, kind: 'item', id: id(2), date: '2024-03-08', snippet: '# Packing list\n\n- [ ] kettle\n- [x] books' },
  ] });
  const { search, counts } = mapSearch(brain, {
    clientSearchId: KEY, query: 'q',
    contentTypes: new Map([[id(1), 'google_docs'], [id(2), 'google_docs']]),
    storedTitles: new Map([[id(1), 'Untitled document'], [id(2), 'Packing list and mover\'s quote']]),
  });
  assert.deepEqual(search.sources.map((s) => [s.via, s.kindLabel, s.title]), [
    ['document', 'doc', 'Tenancy agreement, 22 Linden Street'],
    ['document', 'doc', 'Packing list and mover\'s quote'],
  ]);
  assert.equal(counts.unknownVia, 0);
  assert.doesNotThrow(() => SearchBody.parse(search));
});

test('every source has a title that is not empty, not "unknown" and has no "#"; and a kind word', () => {
  const rows = [
    { n: 1, kind: 'item', id: id(1), snippet: '## **Notes** from _the_ call' },
    { n: 2, kind: 'item', id: id(2), snippet: '' },
    { n: 3, kind: 'item', id: id(3), snippet: '#\n---\n\n   \n> [the plan](https://example.com/x_(y)) for [march][1]' },
    { n: 4, kind: 'fact', id: id(4), snippet: 'runs on tuesdays' },
    { n: 5, kind: 'answer', id: id(5), snippet: null },
    { n: 6, kind: 'saved', id: id(6), snippet: 'a beginner\'s half marathon plan' },
    { n: 7, kind: 'weird', id: id(7), snippet: 'unknown' },
    { n: 8, kind: 'item', id: id(8), snippet: 'From: Sam <sam@example.com>\nSubject: Re: the keys\nDate: Friday\n\nSee you at ten.' },
    { n: 9, kind: 'item', id: id(9), snippet: `${'word '.repeat(40)}end` },
  ];
  const types = new Map<string, string | null>([[id(1), 'journal_entry'], [id(2), 'voice_recording'], [id(3), 'something_new'], [id(8), 'gmail'], [id(9), 'resume']]);
  const { search } = mapSearch(BrainSearch.parse({ summary: 'x[1].', sources: rows }), { clientSearchId: KEY, query: 'q', contentTypes: types });
  assert.deepEqual(search.sources.map((s) => [s.kindLabel, s.title]), [
    ['your note', 'Notes from the call'],
    ['voice note', 'voice note'],
    ['item', 'the plan for march'],
    ['fact', 'runs on tuesdays'],
    ['answer', 'answer'],
    ['saved link', 'a beginner\'s half marathon plan'],
    ['item', 'item'],
    ['mail', 'Re: the keys'],
    ['resume', `${'word '.repeat(15).trim()}…`],
  ]);
  for (const s of search.sources) {
    assert.ok(s.title!.length > 0 && [...s.title!].length <= MAX_TITLE_CHARS);
    assert.doesNotMatch(s.title!, /#|^unknown$|\*\*|\[\]/i);
    assert.notEqual(s.kindLabel, 'unknown');
  }
});

test('kind words: entries by content type, the other kinds by kind, anything unlisted is "item"', () => {
  assert.equal(kindLabelFor('entry', 'google_docs'), 'doc');
  assert.equal(kindLabelFor('entry', 'gmail'), 'mail');
  assert.equal(kindLabelFor('entry', 'text_entry'), 'your note');
  assert.equal(kindLabelFor('entry', 'constructor'), UNKNOWN_KIND_LABEL);
  assert.equal(kindLabelFor('entry', null), UNKNOWN_KIND_LABEL);
  assert.equal(kindLabelFor('saved', 'google_docs'), 'saved link');
  assert.equal(kindLabelFor('unknown', undefined), UNKNOWN_KIND_LABEL);
});

test('plainLine takes markdown marks off and keeps the words', () => {
  assert.equal(plainLine('### 2. **Group 6** ###'), '2. Group 6');
  assert.equal(plainLine('- [ ] buy `milk` and *eggs*'), 'buy milk and eggs');
  assert.equal(plainLine('![][image1] ![alt](data:x) text'), 'text');
  assert.equal(plainLine('[image1]: <data:image/png;base64,AAAA>'), '');
  assert.equal(plainLine('| --- | :-: |'), '');
  assert.equal(plainLine('use "[name] feedback" here'), 'use "[name] feedback" here');
  assert.equal(plainLine('snake_case_name stays, 2 * 3 * 4 stays'), 'snake_case_name stays, 2 * 3 * 4 stays');
});

test('titleFor: stored title first, placeholders skipped, the kind word last; long titles end on a word', () => {
  assert.equal(titleFor({ stored: '  # Info 213: final\nsecond line', text: 'x', kindLabel: 'doc' }), 'Info 213: final');
  assert.equal(titleFor({ stored: 'untitled', text: '(no subject)\nreal words here', kindLabel: 'mail' }), 'real words here');
  assert.equal(titleFor({ stored: null, text: '\n\n', kindLabel: 'doc' }), 'doc');
  assert.equal(firstMeaningfulLine('#\n\n!\nok then'), 'ok then');
  const long = titleFor({ text: 'a'.repeat(200), kindLabel: 'doc' });
  assert.equal([...long].length, MAX_TITLE_CHARS);
  assert.ok(long.endsWith('…'));
});

test('bodyWithoutTitle drops only a first marked heading that repeats the title', () => {
  assert.equal(bodyWithoutTitle('# Packing list\n\n\n- kettle', 'Packing list'), '- kettle');
  assert.equal(bodyWithoutTitle('\n# packing LIST\ntext', 'Packing list'), 'text');
  assert.equal(bodyWithoutTitle('board prep until 8', 'board prep until 8'), 'board prep until 8');
  assert.equal(bodyWithoutTitle('Packing list\n\n- kettle', 'Packing list'), 'Packing list\n\n- kettle');
  assert.equal(bodyWithoutTitle('# Other\n\ntext', 'Packing list'), '# Other\n\ntext');
  assert.equal(bodyWithoutTitle('', 'x'), '');
});

test('astral titles fit both response schemas in UTF-16 units, without splitting surrogate pairs', () => {
  for (const stored of ['AB' + '😀'.repeat(78), '𐐀'.repeat(80), 'A' + '😀'.repeat(39), 'AB' + '😀'.repeat(39)]) {
    const title = titleFor({ stored, kindLabel: 'doc' });
    assert.ok(title.length <= MAX_TITLE_CHARS);
    assert.doesNotMatch(title, /\p{Surrogate}/u);
    const input = { clientSearchId: KEY, query: 'q', contentTypes: new Map([[id(1), 'google_docs']]), storedTitles: new Map([[id(1), stored]]) };
    const { search } = mapSearch(BrainSearch.parse({ summary: 'x[1].', sources: [{ n: 1, kind: 'item', id: id(1) }] }), input);
    const { found } = mapFound(BrainFound.parse({ sources: [{ kind: 'item', id: id(1) }] }), input);
    assert.equal(SearchResponse.parse({ search }).search.sources[0]!.title, title);
    assert.equal(FoundResponse.parse({ found }).found.sources[0]!.title, title);
  }
});
