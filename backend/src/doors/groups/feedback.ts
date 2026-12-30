import { mountFeedbackDoors } from '../../feedback/doors.js';
import type { FeedbackStore } from '../../feedback/store.js';
import type { DoorGroup } from './group.js';

/** The feedback door when nothing was passed in: fail closed and loudly. */
const missing = () => Promise.reject(new Error('feedback is not configured'));
const notConfigured: FeedbackStore = { keep: missing, list: missing, handled: missing };

/** A line to us, "what's going on?" (contract 00 §5c). */
export const feedback: DoorGroup = {
  name: 'feedback',
  routes: ['/v2/feedback'],
  mount: (router, door, deps) => mountFeedbackDoors(router, door, deps.feedback ?? { store: notConfigured }),
};
