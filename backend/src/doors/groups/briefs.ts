import { mountBriefDoors } from '../../briefs/doors.js';
import type { DoorGroup } from './group.js';

/** Today's brief, the list, one brief, the switch (BE1.3, BE1.3b). */
export const briefs: DoorGroup = {
  name: 'briefs',
  routes: ['/v2/briefs/latest', '/v2/briefs/enabled', '/v2/briefs', '/v2/briefs/:id'],
  mount: (router, door, deps) => mountBriefDoors(router, door, deps.briefs),
};
