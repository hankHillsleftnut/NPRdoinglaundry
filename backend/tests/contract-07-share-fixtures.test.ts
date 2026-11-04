import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { ShareCreateBody, ShareResponse, composeContent } from '../src/shares/doors.js';

const fixture = (name: string) => JSON.parse(readFileSync(join(__dirname, '../../docs/team/contracts/fixtures/07', name), 'utf8'));
test('07 share requests and response shapes decode; minimal maps the text request', () => {
  for (const name of ['share.create.request.json', 'share.create.request.text.json']) ShareCreateBody.parse(fixture(name));
  for (const name of ['share.create.response.json', 'share.create.response.minimal.json']) ShareResponse.parse(fixture(name).data);
  const body = ShareCreateBody.parse(fixture('share.create.request.text.json'));
  const response = fixture('share.create.response.minimal.json').data;
  assert.deepEqual(response, { entry: {
    id: response.entry.id, kind: 'shared', text: composeContent(body), createdAt: body.sharedAt,
    day: body.sharedAt.slice(0, 10), reading: 'waiting', clientEntryId: body.clientEntryId,
  }, thing: null });
});
