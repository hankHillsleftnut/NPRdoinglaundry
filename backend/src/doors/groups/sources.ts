import { mountSourceDoors } from '../../sources/doors.js';
import type { DoorGroup } from './group.js';

export const sources: DoorGroup = {
  name: 'sources',
  routes: ['/v2/sources', '/v2/sources/:id/batches', '/v2/sources/:id/connected'],
  mount: (router, door, deps) => mountSourceDoors(router, door, deps.sources ?? {
    sources: {
      connections: () => Promise.reject(new Error('sources are not configured')),
      markConnected: () => Promise.reject(new Error('sources are not configured')),
      jobByKey: () => Promise.reject(new Error('sources are not configured')),
    },
  }),
};
