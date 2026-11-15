import { mountThreadDoors, type ThreadDoorDeps } from '../../threads/doors.js';
import type { DoorGroup } from './group.js';

const no = () => Promise.reject(new Error('threads are not configured'));
/** The thread doors when nothing was passed in: fail closed and loudly. */
const threadsNotConfigured: ThreadDoorDeps = {
  threads: { send: no, tail: no, list: no, get: no, replyBegin: no, replyFinish: no, replyForgetAttempt: no, findLanded: no },
  startIngest: () => undefined,
  breakModels: null,
};

/** The journal as message threads (changes 6 and 36; migration 041). */
export const threads: DoorGroup = {
  name: 'threads',
  routes: ['/v2/journal/messages', '/v2/threads', '/v2/threads/:id', '/v2/threads/:id/messages', '/v2/threads/:id/messages/:mid/reply'],
  mount: (router, door, deps) => mountThreadDoors(router, door, deps.threads ?? threadsNotConfigured),
};
