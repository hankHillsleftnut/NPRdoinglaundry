import assert from 'node:assert/strict';
import { test } from 'node:test';
import { missingSections, withoutComments } from './check-pr-body.mjs';

const full = '## Before\nno button\n\n## After\na button\n\n## Why\npeople asked\n';

test('a full description passes, at any heading level and case', () => {
  assert.deepEqual(missingSections(full), []);
  assert.deepEqual(missingSections(full.replaceAll('## ', '### ').replace('Why', 'why:')), []);
});
test('an empty or missing section is named', () => {
  assert.deepEqual(missingSections('## Before\n\n## After\nx\n## Why\ny'), ['Before']);
  assert.deepEqual(missingSections(null), ['Before', 'After', 'Why']);
});
test("the template's own comments don't count as an answer", () => {
  assert.deepEqual(missingSections('## Before\n<!-- today -->\n## After\n<!--\nlong\n-->\n## Why\n<!-- open'), ['Before', 'After', 'Why']);
  assert.equal(withoutComments('a<!-- b -->c'), 'ac');
});
test('a sub-heading keeps its section, another section ends it', () => {
  assert.deepEqual(missingSections('## Before\n### Phone\ntext\n## After\nx\n## Why\ny'), []);
  assert.deepEqual(missingSections('## Before\n## Tests\ntext\n## After\nx\n## Why\ny'), ['Before']);
});
