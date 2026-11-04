import { mountYouDoors } from '../../you/doors.js';
import type { DoorGroup } from './group.js';

/** The You tab (contract 05): portrait (BE5.know), search (BE5.ask), understanding (BE5.understand) and sources (BE5.source). */
export const you: DoorGroup = {
  name: 'you',
  routes: ['/v2/you/portrait', '/v2/you/search', '/v2/you/understanding', '/v2/you/sources/:kind/:id'],
  mount: (router, door, deps) => mountYouDoors(router, door, deps.you ?? {}),
};
