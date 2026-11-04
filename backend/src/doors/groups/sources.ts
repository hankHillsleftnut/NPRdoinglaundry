import { mountSourceDoors } from '../../sources/doors.js';
import type { DoorGroup } from './group.js';

export const sources: DoorGroup = {
  name: 'sources',
  routes: ['/v2/sources', '/v2/sources/:id/connect', '/v2/knows-you'],
  mount: (router, door, deps) => mountSourceDoors(router, door, deps.sources ?? {
    sources: { connections: () => Promise.reject(new Error('sources are not configured')) },
    onboarding: { latestAnswers: () => Promise.reject(new Error('onboarding is not configured')) },
  }),
};
