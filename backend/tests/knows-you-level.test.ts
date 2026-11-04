import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { KNOWS_YOU_LEVELS, knowsYouLevel, KnowsYouResponse } from '../src/sources/knows-you.js';

for (const [sources, answers, level] of [
  [0, 0, 'little'], [1, 0, 'better'], [0, 3, 'better'],
  [2, 7, 'better'], [3, 6, 'better'], [3, 7, 'well'],
] as const) {
  test(`level at ${sources} sources and ${answers} answers is ${level}`, () => {
    assert.equal(knowsYouLevel(sources, answers), level);
  });
}

test('thresholds are the contract rule', () => {
  assert.deepEqual(KNOWS_YOU_LEVELS, { better: { sources: 1, answers: 3 }, well: { sources: 3, answers: 7 } });
});

for (const level of ['little', 'better', 'well']) {
  test(`contract 01 ${level} fixture decodes with the door schema`, () => {
    const fixture = JSON.parse(readFileSync(join(__dirname, `../../docs/team/contracts/fixtures/01/knows-you.${level}.json`), 'utf8'));
    assert.deepEqual(KnowsYouResponse.parse(fixture.data), fixture.data);
    assert.equal(knowsYouLevel(fixture.data.connectedSources, fixture.data.answers), level);
  });
}
