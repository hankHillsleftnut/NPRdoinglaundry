import { mountShareDoors, type ShareDoorDeps } from '../../shares/doors.js';
import type { DoorGroup } from './group.js';

const sharesNotConfigured: ShareDoorDeps = {
  shares: {
    create: () => Promise.reject(new Error('shares are not configured')),
    ownsGoal: () => Promise.reject(new Error('shares are not configured')),
  },
  startIngest: () => undefined,
};

export const shares: DoorGroup = {
  name: 'shares', routes: ['/v2/shares'],
  mount: (router, door, deps) => mountShareDoors(router, door, deps.shares ?? sharesNotConfigured),
};
