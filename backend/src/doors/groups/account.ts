import { mountAccountDoors, type AccountDoorDeps } from '../../account/doors.js';
import type { DoorGroup } from './group.js';

/** The account door when nothing was passed in: fails closed and loudly. */
const accountNotConfigured: AccountDoorDeps = {
  deletion: {
    request: () => Promise.reject(new Error('account deletion is not configured')),
    start: () => undefined,
    runNow: () => Promise.reject(new Error('account deletion is not configured')),
    sweep: () => Promise.reject(new Error('account deletion is not configured')),
  },
};

/** Deleting the account (BE0.7): open to waitlisted and paused people. */
export const account: DoorGroup = {
  name: 'account',
  routes: ['/v2/account'],
  mount: (router, door, deps) => mountAccountDoors(router, door, { ...accountNotConfigured, ...deps.account }),
};
