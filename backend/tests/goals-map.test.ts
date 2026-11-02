/**
 * Contract 04's honesty rules as pure functions (§0.3-§0.4): status words,
 * the card state at the 14-day edge, nothing-yet vs too-early, the verdict
 * list, unknown line kinds, and `knowMoreOn` across a time zone boundary.
 */
import assert from 'node:assert/strict';
import test from 'node:test';
import {
  GOAL_LINES, PatchGoalIn, assertNoVerdict, cardState, daysSince, doesMoreThanSays, filterLine, localDay, mapStatus, tooEarlyFields, tooEarlyLine,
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

test('PatchGoalIn: exactly one of title or active', () => {
  assert.ok(PatchGoalIn.safeParse({ title: 'learn the cello properly' }).success);
  assert.ok(PatchGoalIn.safeParse({ active: false }).success);
  assert.ok(!PatchGoalIn.safeParse({ title: 'x', active: true }).success);
  assert.ok(!PatchGoalIn.safeParse({}).success);
  assert.ok(!PatchGoalIn.safeParse({ title: '   ' }).success);
  assert.ok(!PatchGoalIn.safeParse({ active: 'yes' }).success);
});
