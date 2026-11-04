import { mountYouDoors } from '../../you/doors.js';
import type { DoorGroup } from './group.js';

/** The You tab (contract 05): the portrait (BE5.know) and search (BE5.ask); sources follow (BE5.source). */
export const you: DoorGroup = {
  name: 'you',
  routes: ['/v2/you/portrait', '/v2/you/search'],
  mount: (router, door, deps) => mountYouDoors(router, door, deps.you ?? {}),
};
