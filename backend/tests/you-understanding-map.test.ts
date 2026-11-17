import assert from 'node:assert/strict';
import test from 'node:test';
import { BrainUnderstanding, mapLetter, mapUnderstanding, UnderstandingResponse } from '../src/you/understanding-map.js';
import { QUESTIONS_YOU } from '../src/you/questions-you.js';
import { UnderstandingCache } from '../src/you/understanding-cache.js';

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const answer = (n = 6, domainId = 'want', confidence = 0.85) => ({ kind: 'answer' as const, id: id(n), questionId: n, question: 'Their private question?', domainId, answer: 'x'.repeat(300), confidence, sources: 3, confirmed: true, register: 'stated' as 'stated' | 'asked', lastMovedAt: null });
const brain = () => BrainUnderstanding.parse({ userId: id(1), asOf: '2026-10-21', answers: [], silent: [], patterns: [], whys: [], goals: [], shifts: [], time: {}, moves: { since: null, items: [] } });

test('eight areas in order and strict response schema', () => {
  const result = mapUnderstanding(brain());
  assert.deepEqual(result.understanding.areas.map((a) => a.id), ['who', 'want', 'do', 'attention', 'people', 'how', 'inTheWay', 'speak']);
  assert.deepEqual(result.understanding.moved, { since: null, answersChanged: 0 });
  UnderstandingResponse.parse({ understanding: result.understanding });
  assert.throws(() => UnderstandingResponse.parse({ understanding: { ...result.understanding, extra: true } }));
});

test('unknown domains kept; silent answers and cap counted; answers sorted', () => {
  const b = brain();
  b.answers = [answer(6, 'who'), ...Array.from({ length: 14 }, (_, n) => answer(14 - n)), { ...answer(99, 'future'), register: 'asked' }, answer(100, 'another')];
  b.silent = [{ domainId: 'who', label: 'private' }];
  const { understanding, counts } = mapUnderstanding(b);
  assert.deepEqual(understanding.areas[0]!.answers, []);
  assert.deepEqual(understanding.areas[1]!.answers.map((a) => a.questionId), Array.from({ length: 12 }, (_, n) => n + 1));
  assert.equal(understanding.areas[8]!.id, 'unknown');
  assert.equal(understanding.areas[8]!.answers[0]!.question, 'their private question?');
  assert.deepEqual(counts, { areas: 9, silent: 1, answers: 14, guesses: 1, moved: 0, dropped: 3, silentWithAnswers: 1, unknownDomains: 2, unknownQuestions: 2, letterParagraphs: 0 });
});

test('confidence boundaries, truncation, guesses, sources, confirmed and moves', () => {
  const b = brain();
  b.answers = [0.249, 0.25, 0.499, 0.5, 0.799, 0.8].map((c, n) => ({ ...answer(n + 1, 'in_the_way', c), register: 'asked' }));
  b.moves.since = '2026-10-14T08:00:00Z';
  b.moves.items = [{ answerId: id(1), questionId: 1, before: null, after: 0.4, isNew: true, newSupporting: 0, newContradicting: 0, evidenceIds: [] }];
  const { understanding, counts } = mapUnderstanding(b);
  const rows = understanding.areas[6]!.answers;
  assert.deepEqual(rows.map((a) => a.dots), [1, 2, 2, 3, 3, 4]);
  assert.deepEqual(rows.map((a) => a.sureness), ['just a hunch', 'just a hunch', 'just a hunch', 'fairly sure', 'fairly sure', 'very sure']);
  assert.deepEqual(rows.map((a) => a.movedThisWeek), [true, false, false, false, false, false]);
  for (const row of rows) { assert.equal(row.answer, 'x'.repeat(280)); assert.equal(row.sourceCount, 3); assert.equal(row.confirmed, true); assert.equal(row.isGuess, true); }
  assert.deepEqual(understanding.moved, { since: '2026-10-14', answersChanged: 1 });
  assert.equal(counts.moved, 1);
  assert.equal(counts.guesses, 6);
  b.moves.since = null;
  assert.equal(mapUnderstanding(b).understanding.moved.answersChanged, 0);
});

test('a move is the brain\'s AnswerMove: confidences are numbers, text is refused', () => {
  const move = { answerId: id(1), questionId: 1, before: 0.25, after: 0.6, isNew: false, newSupporting: 2, newContradicting: 0, evidenceIds: [id(9)] };
  const parse = (m: object) => BrainUnderstanding.safeParse({ ...brain(), moves: { since: '2026-10-14T08:00:00.000Z', items: [m] } }).success;
  assert.equal(parse(move), true);
  assert.equal(parse({ ...move, before: null, isNew: true }), true, 'a new answer has no before');
  assert.equal(parse({ ...move, before: '0.25' }), false);
  assert.equal(parse({ ...move, after: '0.6' }), false);
  const b = brain();
  b.answers = [answer(1, 'who', 0.6)];
  b.moves = { since: '2026-10-14T08:00:00.000Z', items: [move] };
  const { understanding } = mapUnderstanding(BrainUnderstanding.parse(JSON.parse(JSON.stringify(b))));
  assert.equal(understanding.areas[0]!.answers[0]!.movedThisWeek, true, 'matched by answer id');
  assert.deepEqual(understanding.moved, { since: '2026-10-14', answersChanged: 1 });
});

test('question table covers exactly 1–36, lowercase nonempty and pinned fixture copy', () => {
  assert.deepEqual(Object.keys(QUESTIONS_YOU).map(Number), Array.from({ length: 36 }, (_, n) => n + 1));
  for (const line of Object.values(QUESTIONS_YOU)) { assert.ok(line.trim()); assert.equal(line, line.toLowerCase()); }
  assert.equal(QUESTIONS_YOU[6], 'what have you said you want?');
  assert.equal(QUESTIONS_YOU[9], 'what have you quit, and when?');
  assert.equal(QUESTIONS_YOU[23], 'who matters most, as distinct from most frequent?');
});

test('cache expires at five minutes and bounds 500 users by oldest write', () => {
  const cache = new UnderstandingCache();
  const value = mapUnderstanding(brain()).understanding;
  for (let i = 0; i < 500; i++) cache.set(String(i), value, 0);
  cache.set('0', value, 1);
  cache.get('1', 1);
  cache.set('500', value, 1);
  assert.equal(cache.get('1', 1), undefined);
  assert.deepEqual(cache.get('0', 300_000), value);
  assert.equal(cache.get('0', 300_001), undefined);
  cache.forget('500');
  assert.equal(cache.get('500', 2), undefined);
  cache.clear();
  assert.equal(cache.get('2', 2), undefined);
});

// ---- F345: the welcome letter (brain PR #173: GET /understanding/:userId answers `letter { paragraphs, answerIds }`) ----

test('F345: the brain\'s letter passes through: two paragraphs and the answers they came from, inside the strict schema', () => {
  const b = BrainUnderstanding.parse({ ...brain(), answers: [answer(11, 'who'), answer(12, 'do')], letter: { paragraphs: ['You build things with your hands.', 'Lately it has been a boat.'], answerIds: [id(11), id(12)] } });
  const { understanding, counts } = mapUnderstanding(b);
  assert.deepEqual(understanding.letter, { paragraphs: ['You build things with your hands.', 'Lately it has been a boat.'], answerIds: [id(11), id(12)] });
  assert.equal(counts.letterParagraphs, 2);
  UnderstandingResponse.parse({ understanding });
  assert.throws(() => UnderstandingResponse.parse({ understanding: { ...understanding, letter: { ...understanding.letter, extra: true } } }), 'the letter is strict too');
  assert.throws(() => UnderstandingResponse.parse({ understanding: { ...understanding, letter: { paragraphs: ['a', 'b', 'c'], answerIds: [] } } }), 'never three paragraphs');
});

test('F345: a brain without a letter (before PR #173) still reads: the letter is there and empty', () => {
  const { understanding, counts } = mapUnderstanding(brain());
  assert.deepEqual(understanding.letter, { paragraphs: [], answerIds: [] });
  assert.equal(counts.letterParagraphs, 0);
  UnderstandingResponse.parse({ understanding });
});

test('F345: at most two paragraphs, trimmed, empty ones dropped, long ones cut whole; ids are uuids, once each', () => {
  const long = `${'x'.repeat(599)}😀 and more`;
  const letter = mapLetter({ paragraphs: ['  ', 7, `  ${long}  `, ' second. ', 'a third that is never shown'], answerIds: [id(1), 'not-an-id', id(1), null, id(2)], extra: 'ignored' });
  assert.deepEqual(letter.paragraphs, ['x'.repeat(599), 'second.'], 'the emoji would cross 600 and is left out whole');
  assert.deepEqual(letter.answerIds, [id(1), id(2)]);
  UnderstandingResponse.parse({ understanding: { ...mapUnderstanding(brain()).understanding, letter } });
});

test('F345: a letter of the wrong shape never fails the read: it is the empty letter', () => {
  for (const bad of [null, 'a string', 5, [], ['x'], { paragraphs: 'one string' }, { paragraphs: [{ text: 'x' }] }, { answerIds: [id(1)] }]) {
    const b = BrainUnderstanding.parse({ ...brain(), letter: bad });
    assert.deepEqual(mapUnderstanding(b).understanding.letter, { paragraphs: [], answerIds: [] });
  }
});

test('L3: the letter names only answers this response carries: silent, capped and unknown ids are left out, the words stay', () => {
  const b = BrainUnderstanding.parse({
    ...brain(),
    answers: [answer(1, 'who'), answer(2, 'do'), ...Array.from({ length: 13 }, (_, n) => answer(20 + n, 'want'))],
    silent: [{ domainId: 'do', label: 'private' }],
    letter: { paragraphs: ['One.', 'Two.'], answerIds: [id(1), id(2), id(32), id(20), id(999)] },
  });
  const { understanding } = mapUnderstanding(b);
  assert.deepEqual(understanding.letter.paragraphs, ['One.', 'Two.']);
  assert.deepEqual(understanding.letter.answerIds, [id(1), id(20)], 'id 2 is in a silent area, 32 is past the 12 shown, 999 is no answer');
  const shown = new Set(understanding.areas.flatMap((a) => a.answers.map((x) => x.id)));
  assert.ok(understanding.letter.answerIds.every((x) => shown.has(x)));
});
