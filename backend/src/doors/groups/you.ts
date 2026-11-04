import { mountYouDoors } from '../../you/doors.js';
import type { DoorGroup } from './group.js';

/** The You tab (contract 05): portrait (BE5.know), understanding (BE5.understand), sources (BE5.source); search follows (BE5.ask). */
export const you: DoorGroup = {
  name: 'you',
  routes: ['/v2/you/portrait', '/v2/you/understanding', '/v2/you/sources/:kind/:id'],
  mount: (router, door, deps) => mountYouDoors(router, door, deps.you ?? {}),
};
