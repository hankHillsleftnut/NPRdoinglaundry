import { mountGuessDoors } from '../../guesses/doors.js';
import type { DoorGroup } from './group.js';

/** The guess cards (BE1.4). */
export const guesses: DoorGroup = {
  name: 'guesses',
  routes: ['/v2/guesses', '/v2/guesses/:id/why', '/v2/guesses/:id'],
  mount: (router, door, deps) => mountGuessDoors(router, door, deps.guesses),
};
