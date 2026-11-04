import { mountYouDoors } from '../../you/doors.js';
import type { DoorGroup } from './group.js';

/** The You tab (contract 05): portrait (BE5.know) and understanding by area (BE5.understand); search and sources follow. */
export const you: DoorGroup = {
  name: 'you',
  routes: ['/v2/you/portrait', '/v2/you/understanding'],
  mount: (router, door, deps) => mountYouDoors(router, door, deps.you ?? {}),
};
