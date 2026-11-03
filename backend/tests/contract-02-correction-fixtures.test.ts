/**
 * Contract 02's correction fixtures, backend side (testing.md layer 4): every
 * `correction.*.json` the app decodes validates against the corrections doors'
 * zod output schemas, the request fixtures against their body schemas, and
 * the confirm response's echo is the door's echo rule applied to its own
 * `retired` (BE1.7: the fixture used to omit the "built on it" clause).
 */
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import type { z } from 'zod';
import { ConfirmBody, ConfirmOut, CorrectionBody, CorrectionOut, echoFor } from '../src/corrections/doors.js';

const FIXTURES = join(__dirname, '..', '..', 'docs', 'team', 'contracts', 'fixtures', '02');
const read = (file: string) => JSON.parse(readFileSync(join(FIXTURES, file), 'utf8')) as unknown;
const envelope = (file: string) => {
  const body = read(file) as { success: boolean; data: unknown };
  assert.equal(body.success, true, `${file} is a success envelope`);
  return body.data;
};

const responses: Record<string, z.ZodTypeAny> = {
  'correction.applied.json': CorrectionOut,
  'correction.ask.json': CorrectionOut,
  'correction.confirm.json': CorrectionOut,
  'correction.not.json': CorrectionOut,
  'correction.confirm.response.json': ConfirmOut,
};
const requests: Record<string, z.ZodTypeAny> = {
  'correction.request.json': CorrectionBody,
  'correction.request.minimal.json': CorrectionBody,
  'correction.confirm.request.json': ConfirmBody,
};

test('every correction fixture in fixtures/02 is mapped here', () => {
  const files = readdirSync(FIXTURES).filter((f) => /^correction\./.test(f)).sort();
  assert.deepEqual(files, [...Object.keys(responses), ...Object.keys(requests)].sort());
});

for (const [file, schema] of Object.entries(responses)) {
  test(`${file} validates against the door's output schema`, () => {
    const parsed = schema.safeParse(envelope(file));
    assert.ok(parsed.success, parsed.success ? '' : JSON.stringify(parsed.error.issues));
  });
}

for (const [file, schema] of Object.entries(requests)) {
  test(`${file} validates against the door's request schema`, () => {
    const parsed = schema.safeParse(read(file));
    assert.ok(parsed.success, parsed.success ? '' : JSON.stringify(parsed.error.issues));
  });
}

test('the confirm response\'s echo is the echo rule applied to its own target and retired', () => {
  const d = envelope('correction.confirm.response.json') as { target: { text: string }; retired: number; echo: string };
  assert.equal(d.echo, echoFor(d.target.text, d.retired));
});

test('the request fixtures carry only what the door accepts: no userId, a known kind, a uuid', () => {
  const about = read('correction.request.json') as { about: { kind: string; id: string } };
  assert.ok(['fact', 'answer', 'pattern'].includes(about.about.kind));
  assert.ok(!CorrectionBody.safeParse({ ...(read('correction.request.minimal.json') as object), userId: 'x' }).success);
  assert.ok(!ConfirmBody.safeParse({ ...(read('correction.confirm.request.json') as object), userId: 'x' }).success);
});
