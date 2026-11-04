/**
 * Contract 05 fixtures, backend side (testing.md layer 4): every portrait
 * fixture validates against the door's zod schema (src/you/portrait-map.ts).
 * The app decodes the same files. BE5.ask and BE5.source add their fixtures
 * here as they land.
 */
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { z } from 'zod';
import { PortraitResponse } from '../src/you/portrait-map.js';
import { SearchResponse } from '../src/you/search-map.js';

const FIXTURES = join(__dirname, '..', '..', 'docs', 'team', 'contracts', 'fixtures', '05');
const read = (file: string) => JSON.parse(readFileSync(join(FIXTURES, file), 'utf8')) as unknown;
const envelope = (file: string) => {
  const body = read(file) as { success: boolean; data: unknown };
  assert.equal(body.success, true, `${file} is a success envelope`);
  return body.data;
};

const responses: Record<string, z.ZodTypeAny> = {
  // What the door answers today (BE5.know): lines carry `at` and `evidence`.
  'portrait.v1.json': PortraitResponse,
  // The target shape after BE5.2a (people and changed filled); `evidence` absent decodes as [].
  'portrait.json': PortraitResponse,
  'portrait.empty.json': PortraitResponse,
  // BE5.ask: what the search door answers today (every sure unknown) and the target shapes (after BE5.4a).
  'search.found.v1.json': SearchResponse,
  'search.found.json': SearchResponse,
  'search.found.certain-only.json': SearchResponse,
  'search.abstained.nothing.json': SearchResponse,
  'search.abstained.closest.json': SearchResponse,
};

test('every portrait and search response fixture in fixtures/05 is mapped here', () => {
  const files = readdirSync(FIXTURES).filter((f) => /^(portrait|search)/.test(f) && f !== 'search.request.json').sort();
  assert.deepEqual(files, Object.keys(responses).sort());
});

for (const [file, schema] of Object.entries(responses)) {
  test(`${file} validates against the door's output schema`, () => {
    assert.doesNotThrow(() => schema.parse(envelope(file)));
  });
}

test('the schema is strict: a line with a field the contract does not name is refused', () => {
  const data = envelope('portrait.v1.json') as { portrait: { sections: Array<{ lines: Array<Record<string, unknown>> }> } };
  data.portrait.sections[0]!.lines[0]!.note = 'x';
  assert.throws(() => PortraitResponse.parse(data));
});

test('the search schema is strict: a sentence with a field the contract does not name is refused', () => {
  const data = envelope('search.found.v1.json') as { search: { sentences: Array<Record<string, unknown>> } };
  data.search.sentences[0]!.note = 'x';
  assert.throws(() => SearchResponse.parse(data));
});
