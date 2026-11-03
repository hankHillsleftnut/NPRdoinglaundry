/**
 * Contract 04's honesty rules as pure functions (§0.3-§0.4): status words,
 * the card state at the 14-day edge, nothing-yet vs too-early, the verdict
 * list, unknown line kinds, and `knowMoreOn` across a time zone boundary.
 */
import assert from 'node:assert/strict';
import test from 'node:test';
import {
  GOAL_LINES, GoalCardOut, GoalOut, GoalQuestionOut, GoalsListOut, PatchGoalIn, RetroLineOut, assertNoVerdict, cardState, daysSince,
  doesMoreThanSays, filterLine, localDay, mapStatus, tooEarlyFields, tooEarlyLine,
} from '../src/goals/map.js';

const STATED = '2026-10-01T00:00:00.000Z';

test('mapStatus: the brain\'s five words, and anything else is unknown and counted', () => {
  const unknown = { count: 0 };
  assert.equal(mapStatus('active', unknown), 'active');
  assert.equal(mapStatus('quit', unknown), 'off');
  assert.equal(mapStatus('expired', unknown), 'faded');
  assert.equal(mapStatus('merged', unknown), 'merged');
  assert.equal(mapStatus('achieved', unknown), 'done');
  assert.equal(unknown.count, 0);
  assert.equal(mapStatus('paused', unknown), 'unknown');
  assert.equal(mapStatus('', unknown), 'unknown');
  assert.equal(mapStatus('ACTIVE', unknown), 'unknown');
  assert.equal(unknown.count, 3);
  assert.equal(mapStatus('whatever'), 'unknown');
});

test('mapStatus: a prototype key is unknown and counted, never a function', () => {
  const unknown = { count: 0 };
  for (const key of ['toString', 'constructor', 'hasOwnProperty', '__proto__', 'valueOf']) assert.equal(mapStatus(key, unknown), 'unknown', key);
  assert.equal(unknown.count, 5);
});

test('cardState: too early through day 13, compared from day 14', () => {
  const day13 = '2026-10-14T23:59:59.000Z';
  const day14 = '2026-10-15T00:00:00.000Z';
  assert.equal(daysSince(STATED, day13), 13);
  assert.equal(daysSince(STATED, day14), 14);
  assert.equal(cardState({ said: 5, did: 4, statedAt: STATED, now: day13 }), 'tooEarly');
  assert.equal(cardState({ said: 5, did: 4, statedAt: STATED, now: day14 }), 'compared');
  assert.equal(cardState({ said: 0, did: 0, statedAt: STATED, now: STATED }), 'tooEarly');
});

test('cardState: nothingYet only when both counts are 0 and the goal is 14+ days old', () => {
  const day20 = '2026-10-21T06:00:00.000Z';
  assert.equal(cardState({ said: 0, did: 0, statedAt: STATED, now: day20 }), 'nothingYet');
  assert.equal(cardState({ said: 0, did: 0, statedAt: STATED, now: '2026-10-10T06:00:00.000Z' }), 'tooEarly');
  assert.equal(cardState({ said: 1, did: 0, statedAt: STATED, now: day20 }), 'compared');
  assert.equal(cardState({ said: 0, did: 1, statedAt: STATED, now: day20 }), 'compared');
});

test('cardState: a clock behind statedAt reads as day 0, not a negative day', () => {
  assert.equal(daysSince(STATED, '2026-09-30T00:00:00.000Z'), 0);
  assert.equal(cardState({ said: 0, did: 0, statedAt: STATED, now: '2026-09-30T00:00:00.000Z' }), 'tooEarly');
});

test('tooEarlyFields: daysIn counts whole days and knowMoreOn is statedAt + 14 days', () => {
  assert.deepEqual(tooEarlyFields(STATED, '2026-10-10T12:00:00.000Z', 'UTC'), { daysIn: 9, knowMoreOn: '2026-10-15' });
  assert.deepEqual(tooEarlyFields(STATED, STATED, 'UTC'), { daysIn: 0, knowMoreOn: '2026-10-15' });
  // the fixture's goal: stated 12 oct 18:40 UTC → knows more on 26 oct
  assert.deepEqual(tooEarlyFields('2026-10-12T18:40:00.000Z', '2026-10-21T06:00:12.000Z', 'Europe/London'), { daysIn: 8, knowMoreOn: '2026-10-26' });
});

test('knowMoreOn is the person\'s local day across a time zone boundary', () => {
  const statedLateUtc = '2026-10-01T23:30:00.000Z'; // + 14 days = 15 oct 23:30 UTC
  assert.equal(tooEarlyFields(statedLateUtc, statedLateUtc, 'UTC').knowMoreOn, '2026-10-15');
  assert.equal(tooEarlyFields(statedLateUtc, statedLateUtc, 'Asia/Tokyo').knowMoreOn, '2026-10-16');
  assert.equal(tooEarlyFields(statedLateUtc, statedLateUtc, 'America/Los_Angeles').knowMoreOn, '2026-10-15');
  const statedEarlyUtc = '2026-10-01T03:00:00.000Z'; // + 14 days = 15 oct 03:00 UTC
  assert.equal(tooEarlyFields(statedEarlyUtc, statedEarlyUtc, 'America/Los_Angeles').knowMoreOn, '2026-10-14');
});

test('knowMoreOn across a DST change is the local day of the instant the card flips (14 x 24h), not 14 calendar days', () => {
  // stated 25 oct 2026 00:30 in Los Angeles (07:30Z); clocks fall back 1 nov, so +336h is 7 nov 23:30 PST.
  // cardState flips to compared at that instant (daysSince counts 24h blocks), so the label says 7 nov, not 8 nov.
  const stated = '2026-10-25T07:30:00.000Z';
  assert.equal(tooEarlyFields(stated, stated, 'America/Los_Angeles').knowMoreOn, '2026-11-07');
  assert.equal(cardState({ said: 1, did: 1, statedAt: stated, now: '2026-11-08T07:29:59.000Z' }), 'tooEarly'); // 7 nov 23:29 PST
  assert.equal(cardState({ said: 1, did: 1, statedAt: stated, now: '2026-11-08T07:30:00.000Z' }), 'compared'); // 7 nov 23:30 PST
  // spring forward (8 mar 2026): stated 1 mar 23:30 PST (2 mar 07:30Z); +336h is 16 mar 00:30 PDT
  const spring = '2026-03-02T07:30:00.000Z';
  assert.equal(tooEarlyFields(spring, spring, 'America/Los_Angeles').knowMoreOn, '2026-03-16');
  assert.equal(cardState({ said: 1, did: 1, statedAt: spring, now: '2026-03-16T07:29:59.000Z' }), 'tooEarly');
  assert.equal(cardState({ said: 1, did: 1, statedAt: spring, now: '2026-03-16T07:30:00.000Z' }), 'compared');
});

test('localDay: the local calendar day, with an unknown or missing zone read as UTC', () => {
  assert.equal(localDay('2026-10-01T23:30:00.000Z', 'Pacific/Auckland'), '2026-10-02');
  assert.equal(localDay('2026-10-01T23:30:00.000Z', 'UTC'), '2026-10-01');
  assert.equal(localDay('2026-10-01T23:30:00.000Z', null), '2026-10-01');
  assert.equal(localDay('2026-10-01T23:30:00.000Z', 'Not/AZone'), '2026-10-01');
  assert.equal(localDay(new Date('2026-03-01T00:00:00.000Z'), 'UTC'), '2026-03-01');
});

test('the too-early line and the arithmetic behind "does more than says"', () => {
  assert.equal(tooEarlyLine(0), GOAL_LINES.justStarted);
  assert.equal(tooEarlyLine(6), GOAL_LINES.justStarted);
  assert.equal(tooEarlyLine(7), "7 days in. i'll know more next week.");
  assert.equal(tooEarlyLine(13), "13 days in. i'll know more next week.");
  assert.equal(doesMoreThanSays(1, 3), true);
  assert.equal(doesMoreThanSays(2, 3), false);
  assert.equal(doesMoreThanSays(0, 2), false);
  assert.equal(doesMoreThanSays(3, 6), true);
});

test('assertNoVerdict: every word on the closed list is refused, any case, including % and behind', () => {
  for (const bad of [
    'you are on track', 'a bit behind this week', 'Failing at it', 'you failed', 'great job!', 'Well done', 'keep it up',
    'a 3 day streak', '40% there', 'ON TRACK',
  ]) assert.equal(assertNoVerdict(bad), false, bad);
  for (const ok of [
    GOAL_LINES.justStarted, GOAL_LINES.daysIn(9), GOAL_LINES.doesMoreThanSays, 'practice slips in weeks with late meetings.', '',
  ]) assert.equal(assertNoVerdict(ok), true, ok);
});

test('filterLine: keeps the closed kinds, drops unknown kinds and verdict texts, and counts the drops', () => {
  const dropped = { count: 0 };
  const src = [{ kind: 'pattern' as const, id: '00000000-0000-4000-8000-000000000901' }];
  assert.deepEqual(filterLine({ kind: 'pattern', text: 'practice slips in weeks with late meetings.', sources: src }, dropped), {
    kind: 'pattern', text: 'practice slips in weeks with late meetings.', sources: src,
  });
  assert.deepEqual(filterLine({ kind: 'tooEarly', text: GOAL_LINES.daysIn(9) }, dropped), { kind: 'tooEarly', text: GOAL_LINES.daysIn(9), sources: [] });
  assert.equal(dropped.count, 0);
  assert.equal(filterLine({ kind: 'weekday', text: 'most on sundays.' }, dropped), null);
  assert.equal(filterLine({ kind: 'pattern', text: 'you are behind on this one.' }, dropped), null);
  assert.equal(filterLine({ kind: 'doesMoreThanSays', text: '60% of the time.' }, dropped), null);
  assert.equal(dropped.count, 3);
  assert.equal(filterLine({ kind: 'cheer', text: 'great job' }), null);
});

test('filterLine: a text that is not lowercase is dropped and counted, the same rule RetroLineOut enforces (§0.3)', () => {
  const dropped = { count: 0 };
  const capital = 'practice slips in weeks with Tuesday meetings.';
  assert.equal(filterLine({ kind: 'pattern', text: capital }, dropped), null);
  assert.equal(dropped.count, 1);
  assert.ok(!RetroLineOut.safeParse({ kind: 'pattern', text: capital, sources: [] }).success, 'the output check refuses it too');
  const lower = capital.toLowerCase();
  assert.deepEqual(filterLine({ kind: 'pattern', text: lower }, dropped), { kind: 'pattern', text: lower, sources: [] });
  assert.equal(dropped.count, 1);
});

test('filterLine: kind unknown is in the output enum for decoders but never passes the door (§0.5)', () => {
  const dropped = { count: 0 };
  assert.equal(filterLine({ kind: 'unknown', text: 'anything a model wrote.' }, dropped), null);
  assert.equal(dropped.count, 1);
});

const UUID = '00000000-0000-4000-8000-000000000001';
const AT = '2026-10-21T06:00:00.000Z';
const compared = { said: { count: 6 }, did: { state: 'counted', count: 2 }, state: 'compared', computedAt: AT };
const goal = { id: UUID, title: 'learn the cello', status: 'active', origin: 'you', statedAt: STATED, card: compared };

test('RetroLineOut refuses a verdict word or an uppercase letter in the text (§0.3)', () => {
  assert.ok(RetroLineOut.safeParse({ kind: 'pattern', text: 'practice slips in weeks with late meetings.', sources: [] }).success);
  for (const text of ['you are on track.', '40% there.', 'Great Job, 40% on track', 'Practice slips.', 'a 3 day streak.']) {
    assert.ok(!RetroLineOut.safeParse({ kind: 'pattern', text, sources: [] }).success, text);
  }
});

test('GoalCardOut pins state to said/did: tooEarly did is a tooEarly card, 0/0 is nothingYet, never compared (§0.4)', () => {
  assert.ok(GoalCardOut.safeParse(compared).success);
  const tooEarlyDid = { state: 'tooEarly', daysIn: 3, knowMoreOn: '2026-10-15' };
  assert.ok(GoalCardOut.safeParse({ ...compared, did: tooEarlyDid, state: 'tooEarly' }).success);
  assert.ok(!GoalCardOut.safeParse({ ...compared, did: tooEarlyDid, state: 'compared' }).success, 'tooEarly did with compared');
  assert.ok(!GoalCardOut.safeParse({ ...compared, did: tooEarlyDid, state: 'nothingYet' }).success, 'tooEarly did with nothingYet');
  const zero = { ...compared, said: { count: 0 }, did: { state: 'counted', count: 0 } };
  assert.ok(GoalCardOut.safeParse({ ...zero, state: 'nothingYet' }).success);
  assert.ok(!GoalCardOut.safeParse({ ...zero, state: 'compared' }).success, '0/0 compared');
  assert.ok(!GoalCardOut.safeParse({ ...compared, state: 'nothingYet' }).success, '6/2 nothingYet');
  assert.ok(!GoalCardOut.safeParse({ ...compared, state: 'tooEarly' }).success, 'counted did with tooEarly');
});

test('GoalCardOut: the line is earned by the card it sits on (§0.5), and no verdict text gets through', () => {
  const line = (kind: string, text: string) => ({ kind, text, sources: [] });
  assert.ok(!GoalCardOut.safeParse({ ...compared, line: line('pattern', 'Great Job, 40% on track') }).success);
  assert.ok(!GoalCardOut.safeParse({ ...compared, line: line('tooEarly', GOAL_LINES.justStarted) }).success, 'tooEarly line on a compared card');
  assert.ok(!GoalCardOut.safeParse({ ...compared, line: line('doesMoreThanSays', GOAL_LINES.doesMoreThanSays) }).success, '6 said / 2 did');
  const more = { ...compared, said: { count: 2 }, did: { state: 'counted', count: 7 }, line: line('doesMoreThanSays', GOAL_LINES.doesMoreThanSays) };
  assert.ok(GoalCardOut.safeParse(more).success);
});

test('GoalOut couples card, endedAt and mergedInto to status (§1, §3)', () => {
  assert.ok(GoalOut.safeParse(goal).success);
  assert.ok(!GoalOut.safeParse({ ...goal, card: undefined }).success, 'active without a card');
  const off = { ...goal, status: 'off', endedAt: AT, card: undefined };
  assert.ok(GoalOut.safeParse(off).success);
  assert.ok(!GoalOut.safeParse({ ...off, card: compared }).success, 'ended with a card');
  assert.ok(!GoalOut.safeParse({ ...off, endedAt: undefined }).success, 'ended without endedAt');
  assert.ok(!GoalOut.safeParse({ ...off, mergedInto: { id: UUID, title: 'cello' } }).success, 'mergedInto on off');
  // mergedInto is optional even on merged (§1 `mergedInto?`): absent when the target is gone or not the same person's
  assert.ok(GoalOut.safeParse({ ...off, status: 'merged' }).success, 'merged without mergedInto is a legitimate shape');
  assert.ok(GoalOut.safeParse({ ...off, status: 'merged', mergedInto: { id: UUID, title: 'cello' } }).success);
  assert.ok(!GoalOut.safeParse({ ...off, status: 'done', mergedInto: { id: UUID, title: 'cello' } }).success, 'mergedInto on done');
  assert.ok(!GoalOut.safeParse({ ...goal, mergedInto: { id: UUID, title: 'cello' } }).success, 'mergedInto on active');
  // unknown status: the door could not name it, so nothing is required or refused beyond the shape
  assert.ok(GoalOut.safeParse({ ...goal, status: 'unknown', card: undefined }).success);
});

test('GoalsListOut refuses an active goal with no card', () => {
  const list = { goals: [goal], questions: [], ended: { off: 0, faded: 0, merged: 0, done: 0 }, asOf: AT };
  assert.ok(GoalsListOut.safeParse(list).success);
  assert.ok(!GoalsListOut.safeParse({ ...list, goals: [{ ...goal, card: undefined }] }).success);
});

test('GoalQuestionOut: isThisAGoal quotes your words, stillOnIt names the goal, and no verdict word (§0.3, §1)', () => {
  const base = { id: UUID, answers: ['yes', 'notQuite'] };
  const quote = { text: 'i want to learn the cello', writtenOn: '2026-10-12', entryId: UUID };
  assert.ok(GoalQuestionOut.safeParse({ ...base, kind: 'isThisAGoal', question: 'is this a goal?', quote }).success);
  assert.ok(!GoalQuestionOut.safeParse({ ...base, kind: 'isThisAGoal', question: 'is this a goal?' }).success, 'isThisAGoal without quote');
  assert.ok(GoalQuestionOut.safeParse({ ...base, kind: 'stillOnIt', question: 'still on it?', goal: { id: UUID, title: 'cello' } }).success);
  assert.ok(!GoalQuestionOut.safeParse({ ...base, kind: 'stillOnIt', question: 'still on it?' }).success, 'stillOnIt without goal');
  assert.ok(!GoalQuestionOut.safeParse({ ...base, kind: 'stillOnIt', question: 'still on track?', goal: { id: UUID, title: 'cello' } }).success, 'verdict word');
  assert.ok(GoalQuestionOut.safeParse({ ...base, kind: 'unknown', question: 'hm?' }).success);
});

test('PatchGoalIn: exactly one of title or active', () => {
  assert.ok(PatchGoalIn.safeParse({ title: 'learn the cello properly' }).success);
  assert.ok(PatchGoalIn.safeParse({ active: false }).success);
  assert.ok(!PatchGoalIn.safeParse({ title: 'x', active: true }).success);
  assert.ok(!PatchGoalIn.safeParse({}).success);
  assert.ok(!PatchGoalIn.safeParse({ title: '   ' }).success);
  assert.ok(!PatchGoalIn.safeParse({ active: 'yes' }).success);
});
