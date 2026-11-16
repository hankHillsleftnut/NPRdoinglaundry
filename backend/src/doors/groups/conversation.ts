import { mountConversationDoors, type ConversationDoorDeps } from '../../conversation/doors.js';
import type { DoorGroup } from './group.js';

/** The conversation door when nothing was passed in: fail closed and loudly. */
const conversationNotConfigured: ConversationDoorDeps = {
  store: {
    begin: () => Promise.reject(new Error('conversation is not configured')),
    finish: () => Promise.reject(new Error('conversation is not configured')),
    forgetAttempt: () => Promise.reject(new Error('conversation is not configured')),
    refuse: () => Promise.reject(new Error('conversation is not configured')),
    findLanded: () => Promise.reject(new Error('conversation is not configured')),
  },
};

/** Writing to Retro and getting its reply, once per clientTurnId (BE.conversation). `/v2/conversation/stream` stays planned. */
export const conversation: DoorGroup = {
  name: 'conversation',
  routes: ['/v2/conversation'],
  mount: (router, door, deps) => mountConversationDoors(router, door, deps.conversation ?? conversationNotConfigured),
};
