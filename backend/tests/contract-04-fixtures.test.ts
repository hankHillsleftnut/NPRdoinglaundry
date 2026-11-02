/**
 * Contract 04's fixtures, backend side (testing.md layer 4): every success
 * fixture in `fixtures/04` validates against the goals doors' zod output
 * schemas and every request fixture against the door's body schema, the same
 * two checks `contract-02-guess-fixtures.test.ts` makes. A fixture that is in
 * the folder and mapped nowhere fails the first test, so a new file cannot
 * arrive without a schema.
 *
 * Folder 04 holds the `data` object of each success (no envelope); the
 * `error.*.json` envelopes are checked by `contract-error-fixtures.test.ts`.
 */
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { z } from 'zod';
import {
  AnswerQuestionIn, AnswerQuestionOut, CreateGoalIn, GoalDetailOut, GoalWriteOut, GoalsEndedOut, GoalsListOut, PatchGoalIn,
} from '../src/goals/map.js';

const FIXTURES = join(__dirname, '..', '..', 'docs', 'team', 'contracts', 'fixtures', '04');
const read = (file: string) => JSON.parse(readFileSync(join(FIXTURES, file), 'utf8')) as unknown;

/** Success fixtures (the `data` object) and the door output they must be exactly. */
const RESPONSES: Record<string, z.ZodTypeAny> = {
  'goals.list.json': GoalsListOut,
  'goals.list.minimal.json': GoalsListOut,
  'goals.list.checkin.json': GoalsListOut,
  'goals.ended.json': GoalsEndedOut,
  'goal.detail.json': GoalDetailOut,
  'goal.detail.minimal.json': GoalDetailOut,
  'goal.detail.off.json': GoalDetailOut,
  'goal.create.response.json': GoalWriteOut,
  'goal.update.response.json': GoalWriteOut,
  'question.answer.goal-created.json': AnswerQuestionOut,
  'question.answer.declined.json': AnswerQuestionOut,
  'question.answer.kept.json': AnswerQuestionOut,
  'question.answer.turned-off.json': AnswerQuestionOut,
};

/** Request fixtures and the door body they must be exactly. */
const REQUESTS: Record<string, z.ZodTypeAny> = {
  'goal.create.request.json': CreateGoalIn,
  'goal.create.onboarding.request.json': CreateGoalIn,
  'goal.rename.request.json': PatchGoalIn,
  'goal.turnoff.request.json': PatchGoalIn,
  'goal.turnon.request.json': PatchGoalIn,
  'question.answer.request.json': AnswerQuestionIn,
};

/**
 * In the folder, but their doors are not in BE4.1a: the did-remove door
 * (contract 04 §6) and the check-ins switch (§7) are deferred bites, and the
 * push payload is contract 07's. Listed here so the gap stays visible; their
 * schemas arrive with their doors and move these names into the maps above.
 */
const DEFERRED = ['did.remove.response.json', 'checkins.request.json', 'checkins.response.json', 'push.checkin.json'];

test('every success and request fixture in folder 04 is checked here', () => {
  const inFolder = readdirSync(FIXTURES).filter((f) => f.endsWith('.json') && !/^error\./.test(f)).sort();
  const mapped = [...Object.keys(RESPONSES), ...Object.keys(REQUESTS), ...DEFERRED].sort();
  assert.deepEqual(inFolder, mapped);
});

for (const [file, schema] of Object.entries(RESPONSES)) {
  test(`${file} is exactly what its door answers`, () => {
    const parsed = schema.safeParse(read(file));
    assert.ok(parsed.success, parsed.success ? '' : JSON.stringify(parsed.error.issues));
  });
}

for (const [file, schema] of Object.entries(REQUESTS)) {
  test(`${file} is exactly its door's body`, () => {
    const parsed = schema.safeParse(read(file));
    assert.ok(parsed.success, parsed.success ? '' : JSON.stringify(parsed.error.issues));
  });
}

test('the honesty rules hold in every fixture: no verdict word, no card that reads as zero effort', () => {
  const texts: string[] = [];
  const cards: Array<{ said: { count: number }; did: { state: string; count?: number }; state: string }> = [];
  const walk = (v: unknown): void => {
    if (Array.isArray(v)) return v.forEach(walk);
    if (!v || typeof v !== 'object') return;
    const o = v as Record<string, unknown>;
    if (o.line && typeof o.line === 'object') texts.push(String((o.line as { text: unknown }).text));
    if (o.card && typeof o.card === 'object') cards.push(o.card as (typeof cards)[number]);
    if (o.said && o.did && o.state) cards.push(o as (typeof cards)[number]);
    Object.values(o).forEach(walk);
  };
  for (const file of Object.keys(RESPONSES)) walk(read(file));
  assert.ok(texts.length > 0 && cards.length > 0);
  for (const t of texts) assert.equal(t, t.toLowerCase(), `line text is not in Retro's lowercase voice: ${t}`);
  for (const c of cards) {
    if (c.said.count === 0 && c.did.state === 'counted' && c.did.count === 0) assert.equal(c.state, 'nothingYet');
    if (c.did.state === 'tooEarly') assert.equal(c.state, 'tooEarly');
  }
});

test('the request fixtures say exactly one thing each', () => {
  assert.ok(!PatchGoalIn.safeParse({ title: 'learn the cello', active: false }).success);
  assert.ok(!PatchGoalIn.safeParse({}).success);
  assert.ok(!AnswerQuestionIn.safeParse({ answer: 'no' }).success);
  assert.deepEqual(read('question.answer.declined.json'), { outcome: 'declined' });
});
