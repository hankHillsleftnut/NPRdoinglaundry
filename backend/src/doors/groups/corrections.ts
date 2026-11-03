import { mountCorrectionDoors, type CorrectionDoorDeps } from '../../corrections/doors.js';
import type { DoorGroup } from './group.js';

/** The corrections doors when nothing was passed in: fail closed and loudly. */
const correctionsNotConfigured: CorrectionDoorDeps = {
  store: { claim: () => Promise.reject(new Error('corrections are not configured')) },
};

/** "Not right": a correction in the person's words, and its confirm (BE1.7). */
export const corrections: DoorGroup = {
  name: 'corrections',
  routes: ['/v2/corrections', '/v2/corrections/confirm'],
  mount: (router, door, deps) => mountCorrectionDoors(router, door, deps.corrections ?? correctionsNotConfigured),
};
