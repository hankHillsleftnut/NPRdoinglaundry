import { mountLiveDoors } from '../../live/doors.js';
import type { DoorGroup } from './group.js';

/** Live voice (contract 08). With nothing passed in it is off for everyone. */
export const live: DoorGroup = {
  name: 'live',
  routes: ['/v2/voice/live'],
  mount: (router, door, deps) => mountLiveDoors(router, door, deps.live ?? { engines: [], allowed: () => false, sessions: { started: () => undefined } }),
};
