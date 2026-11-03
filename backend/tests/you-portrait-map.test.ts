/**
 * BE5.know: the pure map from the brain's `GET /portrait/:userId` answer to
 * contract 05 §4's `portrait` (src/you/portrait-map.ts). No HTTP, no cache.
 */
import assert from 'node:assert/strict';
import test from 'node:test';
import {
  BRAIN_SLOT_NAMES, MAX_EVIDENCE_PER_LINE, MAX_LINES_PER_SECTION, MAX_TEXT_CHARS, PORTRAIT_SLOTS, PortraitResponse,
  mapPortrait, slotNameFor, viaFor, type BrainPortrait, type BrainSource,
} from '../src/you/portrait-map.js';

const BUILT_AT = '2026-10-21T08:00:04.200Z';
const BRAIN_SLOTS = ['current_goals', 'current_state', 'live_tensions', 'significant_people', 'open_threads', 'self_talk_now', 'what_changed'] as const;
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

const source = (n: number, over: Partial<BrainSource> = {}): BrainSource => ({
  kind: 'raw_content', id: id(n), contentType: 'journal_entry', at: '2026-10-18T07:12:00.000Z', excerpt: `words ${n}`, ...over,
});

type Item = { kind: string; id: string; text: string; at: string | null; sources: BrainSource[] };
const fact = (n: number, over: Partial<Item> = {}): Item => ({ kind: 'fact', id: id(n), text: `fact ${n}`, at: '2026-10-18T07:12:00.000Z', sources: [source(n + 100)], ...over });

/** A brain answer with the given slots populated; every other known slot is empty. */
function brain(populated: Partial<Record<string, Item[]>> = {}): BrainPortrait {
  const slots: Record<string, { slot: string; populated: boolean; items: Item[] }> = {};
  for (const slot of BRAIN_SLOTS) slots[slot] = { slot, populated: false, items: [] };
  for (const [slot, items] of Object.entries(populated)) slots[slot] = { slot, populated: true, items: items ?? [] };
  return { builtAt: BUILT_AT, slots, emptySlots: BRAIN_SLOTS.filter((s) => !populated[s]) };
}

test('the slot table: the brain\'s seven names, in PORTRAIT_SLOTS order, and anything else is unknown', () => {
  assert.deepEqual(BRAIN_SLOTS.map((s) => BRAIN_SLOT_NAMES[s]), [...PORTRAIT_SLOTS]);
  assert.deepEqual([...PORTRAIT_SLOTS], ['goals', 'state', 'tensions', 'people', 'threads', 'selfTalk', 'changed']);
  for (const slot of BRAIN_SLOTS) assert.equal(slotNameFor(slot), BRAIN_SLOT_NAMES[slot]);
  assert.equal(slotNameFor('recent_wins'), 'unknown');
  assert.equal(slotNameFor(''), 'unknown');
});

test('sections and empty always partition the seven, in order, whatever the brain says', () => {
  const cases: Array<[string, BrainPortrait]> = [
    ['all empty', brain()],
    ['all populated', brain(Object.fromEntries(BRAIN_SLOTS.map((s, i) => [s, [fact(i + 1)]])))],
    ['some', brain({ live_tensions: [fact(1, { kind: 'pattern' })], what_changed: [fact(2)] })],
    // A slot the brain marks populated with no items is empty to the app, whatever emptySlots says.
    ['populated but bare', { ...brain({ current_goals: [] }), emptySlots: [] }],
    // emptySlots missing or wrong is never trusted: the items decide.
    ['emptySlots lies', { ...brain({ current_state: [fact(3)] }), emptySlots: [...BRAIN_SLOTS] }],
  ];
  for (const [label, input] of cases) {
    const { portrait } = mapPortrait(input);
    const known = portrait.sections.map((s) => s.slot).filter((s) => s !== 'unknown');
    assert.deepEqual([...known, ...portrait.empty].sort(), [...PORTRAIT_SLOTS].sort(), label);
    const order = [...PORTRAIT_SLOTS];
    assert.deepEqual(known, order.filter((s) => known.includes(s)), `${label}: sections in order`);
    assert.deepEqual(portrait.empty, order.filter((s) => portrait.empty.includes(s)), `${label}: empty in order`);
    for (const section of portrait.sections) assert.ok(section.lines.length > 0, `${label}: a section has lines`);
    assert.doesNotThrow(() => PortraitResponse.parse({ portrait }), label);
  }
  assert.equal(mapPortrait(brain()).portrait.builtAt, BUILT_AT);
});

test('a brain slot the table does not name comes through as unknown, kept and counted', () => {
  const input = brain({ current_goals: [fact(1)] });
  input.slots.recent_wins = { slot: 'recent_wins', populated: true, items: [fact(9)] };
  const { portrait, counts } = mapPortrait(input);
  assert.deepEqual(portrait.sections.map((s) => s.slot), ['goals', 'unknown']);
  assert.equal(portrait.sections[1]!.lines[0]!.text, 'fact 9');
  assert.equal(counts.unknownSlots, 1);
  assert.deepEqual(portrait.empty, ['state', 'tensions', 'people', 'threads', 'selfTalk', 'changed'], 'unknown never appears in empty');
});

test('a fact is a fact ref, a pattern a theme ref, anything else no ref (counted)', () => {
  const { portrait, counts } = mapPortrait(brain({
    current_goals: [fact(1)],
    live_tensions: [fact(2, { kind: 'pattern' })],
    current_state: [fact(3, { kind: 'hunch' })],
  }));
  const line = (slot: string) => portrait.sections.find((s) => s.slot === slot)!.lines[0]!;
  assert.deepEqual(line('goals').ref, { kind: 'fact', id: id(1) });
  assert.deepEqual(line('tensions').ref, { kind: 'theme', id: id(2) });
  assert.equal('ref' in line('state'), false);
  assert.equal(counts.noRef, 1);
});

test('at is the brain\'s ISO date and is omitted when null or not a date', () => {
  const { portrait } = mapPortrait(brain({ current_goals: [fact(1), fact(2, { at: null }), fact(3, { at: 'yesterday' })] }));
  const lines = portrait.sections[0]!.lines;
  assert.equal(lines[0]!.at, '2026-10-18T07:12:00.000Z');
  assert.equal('at' in lines[1]!, false);
  assert.equal('at' in lines[2]!, false);
});

test('the via table (BE5.ask\'s closed table): content types to the contract\'s Via', () => {
  const table: Array<[string | null, string]> = [
    ['text_entry', 'journal'], ['journal_entry', 'journal'],
    ['voice_recording', 'voice'], ['voice_journal', 'voice'], ['video_entry', 'voice'],
    ['conversation', 'conversation'], ['calendar', 'calendar'], ['healthkit', 'health'],
    ['onboarding_profile', 'other'], ['self', 'other'], ['contacts', 'other'], ['photos', 'other'], ['apple_music', 'other'], ['screen_time', 'other'],
    [null, 'unknown'], ['', 'unknown'], ['mail', 'unknown'], ['JOURNAL_ENTRY', 'unknown'],
  ];
  for (const [contentType, via] of table) assert.equal(viaFor(contentType), via, String(contentType));
});

test('evidence: raw_content is an entry with its via and UTC day; source_item and any other kind are unknown, counted', () => {
  const { portrait, counts } = mapPortrait(brain({
    current_goals: [fact(1, {
      sources: [
        source(1, { contentType: 'calendar', at: '2026-10-20T23:30:00.000Z', excerpt: 'planning review' }),
        source(2, { kind: 'source_item', contentType: null, at: '2026-10-19T09:00:00.000Z', excerpt: null }),
        source(3, { kind: 'photo' as BrainSource['kind'], contentType: 'photos', at: '2026-10-17T00:00:00.000Z', excerpt: 'x' }),
        source(4, { contentType: 'mail', at: 'not a date', excerpt: 'y' }),
      ],
    })],
  }));
  const evidence = portrait.sections[0]!.lines[0]!.evidence;
  assert.deepEqual(evidence[0], { source: { kind: 'entry', id: id(1) }, via: 'calendar', date: '2026-10-20', excerpt: 'planning review', stance: 'supports' });
  assert.deepEqual(evidence[1], { source: { kind: 'unknown', id: id(2) }, via: 'unknown', date: '2026-10-19', excerpt: '', stance: 'supports' });
  assert.deepEqual(evidence[2], { source: { kind: 'unknown', id: id(3) }, via: 'unknown', date: '2026-10-17', excerpt: 'x', stance: 'supports' });
  assert.deepEqual(evidence[3], { source: { kind: 'entry', id: id(4) }, via: 'unknown', excerpt: 'y', stance: 'supports' }, 'an unparseable at has no date');
  assert.equal(counts.unknownSourceKinds, 2);
  assert.equal(counts.unknownVia, 1, 'only a raw_content source with an unlisted content type (mail) is an unknown via; the other kinds are counted as unknown source kinds');
  assert.equal(counts.evidence, 4);
});

test('text and excerpts are cut at 280 characters with no ellipsis; the 6-line and 5-source caps drop extras and count them', () => {
  const long = 'x'.repeat(400);
  const items = Array.from({ length: 8 }, (_, i) => fact(i + 1, { text: long, sources: Array.from({ length: 7 }, (_, j) => source(10 * i + j, { excerpt: long })) }));
  const { portrait, counts } = mapPortrait(brain({ current_goals: items }));
  const lines = portrait.sections[0]!.lines;
  assert.equal(lines.length, MAX_LINES_PER_SECTION);
  assert.equal(MAX_LINES_PER_SECTION, 6);
  assert.equal(MAX_EVIDENCE_PER_LINE, 5);
  assert.equal(MAX_TEXT_CHARS, 280);
  assert.equal(lines[0]!.text.length, 280);
  assert.equal(lines[0]!.text.endsWith('…'), false);
  assert.equal(lines[0]!.evidence.length, 5);
  assert.equal(lines[0]!.evidence[0]!.excerpt.length, 280);
  assert.deepEqual(lines.map((l) => l.ref!.id), [1, 2, 3, 4, 5, 6].map(id), 'the brain\'s first six, in its order');
  assert.equal(counts.dropped, 2 + 6 * 2, 'two lines and two sources per kept line');
  assert.equal(counts.lines, 6);
  assert.equal(counts.sections, 1);
  assert.equal(counts.empty, 6);
});

test('the 280 cut never splits a surrogate pair: an emoji straddling the limit is left out whole, never a lone surrogate', () => {
  const straddles = 'x'.repeat(279) + '😀' + 'y'.repeat(20);
  const fits = 'x'.repeat(278) + '😀' + 'y'.repeat(20);
  const { portrait } = mapPortrait(brain({ current_goals: [fact(1, { text: straddles, sources: [source(11, { excerpt: straddles }), source(12, { excerpt: fits })] })] }));
  const line = portrait.sections[0]!.lines[0]!;
  assert.equal(line.text, 'x'.repeat(279), 'the emoji at 279-280 is dropped whole');
  assert.equal(line.text.length, 279);
  assert.equal(line.evidence[0]!.excerpt, 'x'.repeat(279));
  assert.equal(line.evidence[1]!.excerpt, 'x'.repeat(278) + '😀', 'an emoji that fits inside 280 units is kept');
  assert.equal(line.evidence[1]!.excerpt.length, 280);
  for (const s of [line.text, ...line.evidence.map((e) => e.excerpt)]) {
    assert.equal(/[\uD800-\uDBFF]$/.test(s), false, 'never ends on a high surrogate');
    assert.equal(/[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]/.test(s), false, 'no lone surrogate anywhere');
    assert.ok(s.length <= MAX_TEXT_CHARS);
  }
  assert.doesNotThrow(() => PortraitResponse.parse({ portrait }));
});

test('a line with no text is dropped and counted, so an empty section is listed as empty', () => {
  const { portrait, counts } = mapPortrait(brain({ current_goals: [fact(1, { text: '' }), fact(2, { text: '   ' })] }));
  assert.deepEqual(portrait.sections, []);
  assert.ok(portrait.empty.includes('goals'));
  assert.equal(counts.dropped, 2);
});

test('the counts are numbers only and describe the whole answer', () => {
  const { counts } = mapPortrait(brain({ current_goals: [fact(1), fact(2)], live_tensions: [fact(3, { kind: 'pattern', sources: [] })] }));
  assert.deepEqual(counts, { sections: 2, lines: 3, evidence: 2, empty: 5, dropped: 0, unknownSlots: 0, unknownVia: 0, unknownSourceKinds: 0, noRef: 0 });
  for (const value of Object.values(counts)) assert.equal(typeof value, 'number');
});
