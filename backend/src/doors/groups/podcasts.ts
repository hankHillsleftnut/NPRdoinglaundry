import { mountPodcastDoors, type PodcastDoorDeps } from '../../podcasts/doors.js';
import type { DoorGroup } from './group.js';

/** The podcasts door when nothing was passed in: fails closed and loudly. */
const podcastsNotConfigured: PodcastDoorDeps = {
  podcasts: { library: () => Promise.reject(new Error('podcasts are not configured')) },
  briefs: { listBeforeCreated: () => Promise.reject(new Error('podcasts are not configured')) },
};

/** The podcasts tab: this week's episode, earlier episodes and briefs (BE3.x.lib); one episode (BE.episode-times); feedback on it (BE.episode-feedback). */
export const podcasts: DoorGroup = {
  name: 'podcasts',
  routes: ['/v2/podcasts', '/v2/episodes/:id', '/v2/episodes/:id/feedback'],
  mount: (router, door, deps) => mountPodcastDoors(router, door, deps.podcasts ?? podcastsNotConfigured),
};
