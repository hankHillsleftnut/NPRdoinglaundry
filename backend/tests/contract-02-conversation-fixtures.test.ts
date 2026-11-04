/**
 * Contract 02's conversation fixtures, backend side (testing.md layer 4): the
 * request fixture parses with the door's body schema and both response
 * fixtures with its response schema.
 */
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { ConversationBody, ConversationOut } from '../src/conversation/doors.js';

const FIXTURES = join(__dirname, '..', '..', 'docs', 'team', 'contracts', 'fixtures', '02');
const read = (file: string) => JSON.parse(readFileSync(join(FIXTURES, file), 'utf8')) as unknown;

test('every conversation fixture in fixtures/02 is checked here', () => {
  const files = readdirSync(FIXTURES).filter((f) => /^conversation\./.test(f)).sort();
  assert.deepEqual(files, ['conversation.request.json', 'conversation.response.json', 'conversation.response.silent.json']);
});

test('the request fixture parses', () => {
  const parsed = ConversationBody.safeParse(read('conversation.request.json'));
  assert.equal(parsed.success, true);
});

test('both response fixtures parse with the response schema', () => {
  for (const file of ['conversation.response.json', 'conversation.response.silent.json']) {
    const body = read(file) as { success: boolean; data: unknown };
    assert.equal(body.success, true, file);
    assert.equal(ConversationOut.safeParse(body.data).success, true, file);
  }
  const silent = read('conversation.response.silent.json') as { data: { reply: { text: string } } };
  assert.equal(silent.data.reply.text, '');
});

test('the schemas refuse what the contract does not name', () => {
  const req = read('conversation.request.json') as Record<string, unknown>;
  assert.equal(ConversationBody.safeParse({ ...req, userId: 'x' }).success, false);
  assert.equal(ConversationOut.safeParse({ reply: { text: 'x', intent: 'chat', used: [], cut: [] } }).success, false);
  assert.equal(ConversationOut.safeParse({ reply: { text: 'x', intent: 'shout', used: [] } }).success, false);
});
