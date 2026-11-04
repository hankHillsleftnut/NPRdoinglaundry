import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { KnowsYouResponse } from '../src/sources/knows-you.js';

const dir = join(__dirname, '../../docs/team/contracts/fixtures/01');

for (const level of ['little', 'better', 'well']) {
  test(`knows-you.${level}.json decodes with the door's KnowsYouResponse`, () => {
    const fixture = JSON.parse(readFileSync(join(dir, `knows-you.${level}.json`), 'utf8'));
    assert.equal(KnowsYouResponse.parse(fixture.data).level, level);
  });
}
