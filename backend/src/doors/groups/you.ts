import { mountYouDoors } from '../../you/doors.js';
import type { DoorGroup } from './group.js';

/** The You tab (contract 05): the portrait (BE5.know); search and sources follow (BE5.ask, BE5.source). */
export const you: DoorGroup = {
  name: 'you',
  routes: ['/v2/you/portrait'],
  mount: (router, door, deps) => mountYouDoors(router, door, deps.you ?? {}),
};
