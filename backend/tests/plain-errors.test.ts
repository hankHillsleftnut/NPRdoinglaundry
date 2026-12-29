/** SEC-36: a route never answers with an error's own words, which can name tables, columns and stored values. */
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { plainError } from '../src/routes/plain-error.js';

test('the caller gets the plain sentence; the log gets the kind of error, not its words', () => {
  const lines: string[] = [];
  const original = console.error;
  console.error = (line: string) => { lines.push(line); };
  try {
    const said = plainError('goals', new TypeError('duplicate key value (email)=(someone@example.com)'), 'Failed to create goal');
    assert.equal(said, 'Failed to create goal');
  } finally {
    console.error = original;
  }
  assert.deepEqual(lines, ['[goals] Failed to create goal (TypeError)']);
});

test('no mounted old route puts an error\'s message in its answer', () => {
  const dir = join(__dirname, '..', 'src', 'routes');
  // pipeline.ts is no longer mounted: /pipeline answers 410 (app.ts). The admin routes answer only the founder.
  const files = readdirSync(dir).filter((f) => f.endsWith('.ts') && f !== 'pipeline.ts' && !f.startsWith('admin'));
  assert.ok(files.includes('goals.ts') && files.includes('integrations.ts'));
  for (const f of files) {
    assert.doesNotMatch(readFileSync(join(dir, f), 'utf8'), /\berror: \(?(err|error|e) instanceof Error/, f);
  }
});
