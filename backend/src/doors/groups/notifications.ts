import { mountNotificationDoors, type NotificationDoorDeps } from '../../notifications/doors.js';
import type { DoorGroup } from './group.js';

/** The doors when nothing was passed in: fail closed and loudly. */
const notConfigured: NotificationDoorDeps = {
  preferences: {
    get: () => Promise.reject(new Error('notification preferences are not configured')),
    set: () => Promise.reject(new Error('notification preferences are not configured')),
  },
};

/** Which kinds Retro may send (contract 07 §5.4; change 52). */
export const notifications: DoorGroup = {
  name: 'notifications',
  routes: ['/v2/notifications/preferences'],
  mount: (router, door, deps) => mountNotificationDoors(router, door, deps.notifications ?? notConfigured),
};
