import { mountUsageDoors } from '../../usage/doors.js';
import type { DoorGroup } from './group.js';

/** What the app did, so we can see where people stop (contract 00 §5b). Not passed in: not keeping, and the door says so. */
export const usage: DoorGroup = {
  name: 'usage',
  routes: ['/v2/events'],
  mount: (router, door, deps) => mountUsageDoors(router, door, deps.usage ?? { writer: null }),
};
