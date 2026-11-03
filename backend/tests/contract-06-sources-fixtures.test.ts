import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { SourcesResponse } from '../src/sources/map.js';
import { SOURCE_COPY } from '../src/sources/copy.js';
import { INTEGRATION_CATALOG } from '../src/services/integration-catalog.js';

test('contract 06 sources fixtures decode, including the nullable shape', () => {
  for (const name of ['sources.json', 'sources.minimal.json']) {
    const fixture = JSON.parse(readFileSync(join(__dirname, '../../docs/team/contracts/fixtures/06', name), 'utf8'));
    assert.deepEqual(SourcesResponse.parse(fixture.data), fixture.data);
  }
  assert.deepEqual(Object.keys(SOURCE_COPY).sort(), INTEGRATION_CATALOG.map((e) => e.id).sort());
  for (const copy of Object.values(SOURCE_COPY)) {
    for (const value of Object.values(copy)) if (value) assert.equal(value, value.toLowerCase());
  }
});
