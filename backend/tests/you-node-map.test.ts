/**
 * BE5.node, the pure part: the brain's claim read mapped to contract 05 §3's node.
 * Names, sureness, via, the unknown-source count, the 280 and 20 cuts, movedAt.
 */
import assert from 'node:assert/strict';
import test from 'node:test';
import { mapNode, type BrainClaim } from '../src/you/node-map.js';

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

const claim = (over: Partial<BrainClaim['claim']> = {}): BrainClaim['claim'] => ({
  kind: 'answer', id: id(701), text: 'the job decision', confidence: 0.3, sources: 2,
  movedAt: '2026-10-18T21:00:00.000Z', confirmed: false, register: 'asked', question: null, questionId: 28, ...over,
});
const row = (n: number, over: Partial<BrainClaim['evidence'][number]> = {}): BrainClaim['evidence'][number] => ({
  kind: 'raw_content', id: id(n), contentType: 'journal_entry', at: '2026-10-18T07:12:00.000Z', excerpt: 'a line', stance: 'supports', ...over,
});
const map = (c: BrainClaim['claim'], evidence: BrainClaim['evidence'] = [], total = evidence.length) => mapNode({ claim: c, evidence, total });

test('the name: an answer takes the table line without its question mark', () => {
  assert.equal(map(claim()).node.name, "what's weighing on you");
});

test('the name: cut to 40 at a word, never mid-word', () => {
  // question 2 is longer than 40 characters
  const { node } = map(claim({ questionId: 2 }));
  assert.ok(node.name.length <= 40);
  assert.equal(node.name, 'what are you building or responsible for');
  const long = map(claim({ questionId: null, question: 'Supercalifragilisticexpialidocious and then some more words after' }));
  assert.ok(long.node.name.length <= 40);
  assert.equal(long.node.name, 'supercalifragilisticexpialidocious and');
});

test('the name: no table line falls back to the brain question, lowercased at its first letter', () => {
  assert.equal(map(claim({ questionId: null, question: 'What is on your mind' })).node.name, 'what is on your mind');
  assert.equal(map(claim({ questionId: 9999, question: 'Where Do You Live?' })).node.name, 'where Do You Live');
});

test('the name: a fact takes the first 40 characters of its text', () => {
  const text = 'priya is your sister and she lives in the north of the country';
  const { node } = map(claim({ kind: 'fact', text, questionId: null, register: null }));
  assert.equal(node.name, Array.from(text).slice(0, 40).join(''));
});

test('sureness follows the SURENESS words; isGuess is register asked; sourceCount is sources', () => {
  assert.equal(map(claim({ confidence: 0.49 })).node.claim?.sureness, 'just a hunch');
  assert.equal(map(claim({ confidence: 0.5 })).node.claim?.sureness, 'fairly sure');
  assert.equal(map(claim({ confidence: 0.8 })).node.claim?.sureness, 'very sure');
  assert.equal(map(claim({ register: 'asked' })).node.claim?.isGuess, true);
  assert.equal(map(claim({ register: 'stated' })).node.claim?.isGuess, false);
  assert.equal(map(claim({ register: null })).node.claim?.isGuess, false);
  assert.equal(map(claim({ sources: 5 })).node.claim?.sourceCount, 5);
  assert.equal(map(claim()).node.claim?.canConfirm, true);
  assert.deepEqual(map(claim({ kind: 'fact' })).node.claim?.ref, { kind: 'fact', id: id(701) });
});

test('movedAt is ISO and omitted when null', () => {
  assert.equal(map(claim()).node.claim?.movedAt, '2026-10-18T21:00:00.000Z');
  assert.equal('movedAt' in map(claim({ movedAt: null })).node.claim!, false);
});

test('claim text is cut to 280', () => {
  assert.equal(map(claim({ text: 'x'.repeat(400) })).node.claim?.text.length, 280);
});

test('evidence: via comes from viaFor, the date is the UTC day, the excerpt is cut to 280, null is ""', () => {
  const { node, counts } = map(claim(), [
    row(1, { contentType: 'voice_journal', at: '2026-10-02T23:59:59.000Z' }),
    row(2, { contentType: 'calendar', excerpt: 'e'.repeat(500) }),
    row(3, { excerpt: null, stance: 'contradicts' }),
  ]);
  assert.deepEqual(node.evidence.map((e) => e.via), ['voice', 'calendar', 'journal']);
  assert.equal(node.evidence[0]!.date, '2026-10-02');
  assert.deepEqual(node.evidence[0]!.source, { kind: 'entry', id: id(1) });
  assert.equal(node.evidence[1]!.excerpt.length, 280);
  assert.equal(node.evidence[2]!.excerpt, '');
  assert.equal(node.evidence[2]!.stance, 'contradicts');
  assert.equal(counts.dropped, 0);
});

test('evidence: a source_item is unknown, via unknown, and counted; so is a content type the table lacks', () => {
  const { node, counts } = map(claim(), [row(1, { kind: 'source_item', contentType: null }), row(2, { contentType: 'something_new' }), row(3)]);
  assert.deepEqual(node.evidence[0]!.source, { kind: 'unknown', id: id(1) });
  assert.equal(node.evidence[0]!.via, 'unknown');
  assert.equal(node.evidence[1]!.via, 'unknown');
  assert.equal(counts.dropped, 2);
});

test('evidence: at most 20 rows; evidenceTotal is the brain total', () => {
  const rows = Array.from({ length: 25 }, (_, i) => row(100 + i));
  const { node } = map(claim(), rows, 31);
  assert.equal(node.evidence.length, 20);
  assert.equal(node.evidenceTotal, 31);
});

test('the node carries no mentions, no linked chips and no question for a belief', () => {
  const { node } = map(claim());
  assert.deepEqual(node.ref, { kind: 'unknown', id: id(701) });
  assert.equal(node.kindLabel, 'belief');
  assert.deepEqual(node.linked, []);
  assert.equal(node.question, null);
  assert.equal('mentions' in node, false);
});
