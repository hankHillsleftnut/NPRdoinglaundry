import { mountInviteDoors } from '../../invites/doors.js';
import type { DoorGroup } from './group.js';

/** Access, the waitlist and invites (BE0.12). */
export const invites: DoorGroup = {
  name: 'invites',
  routes: ['/v2/access', '/v2/waitlist', '/v2/invites/check', '/v2/invites/redeem', '/v2/invites/mine'],
  mount: (router, door, deps) => mountInviteDoors(router, door, deps.invites),
};
