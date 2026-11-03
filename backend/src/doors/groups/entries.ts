import { mountEntryDoors } from '../../entries/doors.js';
import type { DoorGroup } from './group.js';

/** The journal: sending and today (BE1.1), the list and one entry (BE1.5), what Retro took (BE1.6). */
export const entries: DoorGroup = {
  name: 'entries',
  routes: ['/v2/entries/today', '/v2/entries', '/v2/entries/:id', '/v2/entries/:id/took'],
  mount: (router, door, deps) => mountEntryDoors(router, door, deps.entries),
};
