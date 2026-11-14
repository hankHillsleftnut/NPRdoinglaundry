/**
 * WK.onboarding-voice: POST /v2/onboarding/reflect, the line Retro says back after a spoken answer. v0 is a
 * placeholder (reflect.ts): no model, no store. The door suite proves auth, the gate, validation and the limit;
 * the rest proves the shape, the 20-word cap and the 8-word quote cap, and that nothing about the words is logged.
 */
import assert from 'node:assert/strict';
import test from 'node:test';
import { doorSuite } from './support/door-suite.js';
import { startHarness } from './support/harness.js';
import { MAX_QUOTED_WORDS, MAX_REFLECTION_WORDS, meant, placeholderReflection, ReflectResponse } from '../src/onboarding/reflect.js';
import { MAX_ANSWER_UNITS } from '../src/onboarding/profile.js';

const USER = '11111111-1111-4111-8111-111111111111';
const body = { question: 'first, where are you based?', answer: "um, i'm in london" };

doorSuite({
  method: 'POST', path: '/v2/onboarding/reflect', bucket: 'read',
  validBody: body,
  invalid: { body: { ...body, userId: USER } },
  expect: () => ({ reflection: "you're in london. got it.", placeholder: true }),
});

const count = (s: string) => s.split(/\s+/).filter(Boolean).length;
/** The longest run of the answer's words that appears, together and in order, in the reflection. */
function longestQuote(answer: string, reflection: string): number {
  const a = answer.toLowerCase().split(/\s+/).map((w) => w.replace(/[^a-z0-9']/g, ''));
  const r = reflection.toLowerCase().split(/\s+/).map((w) => w.replace(/[^a-z0-9']/g, ''));
  let best = 0;
  for (let i = 0; i < a.length; i++) {
    for (let j = 0; j < r.length; j++) {
      let n = 0;
      while (i + n < a.length && j + n < r.length && a[i + n] !== '' && a[i + n] === r[j + n]) n++;
      best = Math.max(best, n);
    }
  }
  return best;
}

test('the reflection: one line, under 20 words, never more than 8 of their words, marked placeholder', async () => {
  const answers = [
    'yes',
    'london',
    "i don't know",
    'um, uh, not sure',
    'i live in paris, actually no, london, near the river with my partner and our two cats who are very loud',
    'the seed is raised, and i sleep before midnight every single night of the week without fail and feel great about it',
    'a '.repeat(4000).trim(),
  ];
  for (const answer of answers) {
    const line = placeholderReflection(answer);
    assert.ok(count(line) < MAX_REFLECTION_WORDS, `${count(line)} words: ${line}`);
    assert.ok(longestQuote(answer, line) <= MAX_QUOTED_WORDS, line);
    assert.equal(line, line.toLowerCase(), 'lowercase, as Retro writes');
  }
});

test('a correction: only what came after it is reflected; fillers are dropped; i becomes you', () => {
  assert.deepEqual(meant('i live in paris, actually no, london'), ['london']);
  assert.equal(placeholderReflection('um i live in paris, actually no, london'), 'london. got it.');
  assert.equal(placeholderReflection("I'm working on the app and it is going slowly"), "so, you're working on the app. thank you for sharing that.");
  assert.equal(placeholderReflection("i don't know"), "that's okay. not knowing is an answer too.");
});

test('the door: 200 with the shape; an empty or over-long answer is invalid_request; nothing about the words in the log', async () => {
  const h = await startHarness();
  try {
    const auth = { Authorization: `Bearer ${h.asUser(USER)}` };
    const ok = await h.request('POST', '/v2/onboarding/reflect', { question: 'what are you working on?', answer: 'retrospect, slowly' }, auth);
    assert.equal(ok.status, 200);
    const data = ReflectResponse.parse((ok.body as { data: unknown }).data);
    assert.equal(data.placeholder, true);
    assert.equal(data.reflection, 'retrospect. got it.');

    const tooLong = await h.request('POST', '/v2/onboarding/reflect', { question: 'q?', answer: 'a'.repeat(MAX_ANSWER_UNITS + 1) }, auth);
    assert.equal(tooLong.status, 400);
    assert.equal((tooLong.body as { error: { code: string } }).error.code, 'invalid_request');
    const empty = await h.request('POST', '/v2/onboarding/reflect', { question: 'q?', answer: '   ' }, auth);
    assert.equal(empty.status, 400);

    const unauthenticated = await h.request('POST', '/v2/onboarding/reflect', body, {});
    assert.equal(unauthenticated.status, 401);

    const logged = h.logLines.join('\n');
    assert.ok(h.logLines.length >= 1);
    assert.ok(!logged.includes('retrospect, slowly') && !logged.includes('london'), 'the words never reach a log line');
  } finally {
    await h.close();
  }
});
