/**
 * 24b: the app's threads fixtures (docs/team/contracts/fixtures/02/thread*.json) are exactly what the thread doors'
 * zod schemas accept, so the app's contract tests (LiveThreadsTests, ContractFixtureTests) decode the doors' real shapes.
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { GetResponse, ListResponse, MessageBody, ReplyResponse, SendResponse } from '../src/threads/doors.js';

const dir = join(__dirname, '../../docs/team/contracts/fixtures/02');
const read = (name: string) => JSON.parse(readFileSync(join(dir, `${name}.json`), 'utf8')) as { success?: boolean; data?: unknown };

test('thread.send.request is a body the send door accepts', () => {
  const body = MessageBody.parse(read('thread.send.request'));
  assert.equal(body.kind, 'typed');
});

for (const name of ['thread.send.response', 'thread.send.response.same']) {
  test(`${name} is the send door's response`, () => {
    const fixture = read(name);
    assert.equal(fixture.success, true);
    SendResponse.parse(fixture.data);
  });
}

test("thread.get is the thread door's response: a reply, a silent one, a pending one, a swept one", () => {
  const got = GetResponse.parse(read('thread.get').data);
  const states = got.messages.filter((m) => m.role === 'person').map((m) => m.replyState);
  assert.deepEqual(states, ['done', 'silent', 'pending', 'none', 'done']);
  assert.equal(got.messages.filter((m) => m.role === 'retro').length, 1);
});

test("threads.list is the list door's response, with a legacy thread", () => {
  const listed = ListResponse.parse(read('threads.list').data);
  assert.deepEqual(listed.threads.map((t) => t.legacy), [false, true]);
});

test('thread.reply and thread.reply.silent are the reply door\'s responses', () => {
  assert.equal(ReplyResponse.parse(read('thread.reply').data).reply?.role, 'retro');
  assert.equal(ReplyResponse.parse(read('thread.reply.silent').data).reply, null);
});
