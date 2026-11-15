import type { CorrectionDoorDeps } from '../../corrections/doors.js';
import { mountYouDoors } from '../../you/doors.js';
import type { DoorGroup } from './group.js';

/** The corrections deps when none were passed in: fail closed and loudly, as the corrections group does. */
const correctionsNotConfigured: CorrectionDoorDeps = {
  store: { claim: () => Promise.reject(new Error('corrections are not configured')) },
};

/** The You tab (contract 05): portrait (BE5.know), understanding (BE5.understand), sources (BE5.source), one belief and its verdict (BE5.node), search (BE5.ask) and its fast list of sources (Y.live-steps). */
export const you: DoorGroup = {
  name: 'you',
  routes: ['/v2/you/portrait', '/v2/you/search', '/v2/you/search/sources', '/v2/you/understanding', '/v2/you/sources/:kind/:id', '/v2/you/nodes/:kind/:id', '/v2/you/claims/:kind/:id/verdict'],
  // The verdict's "not right" is the corrections door's own work, so it gets the same deps the corrections group has.
  mount: (router, door, deps) => mountYouDoors(router, door, { ...(deps.you ?? {}), corrections: deps.corrections ?? correctionsNotConfigured }),
};
