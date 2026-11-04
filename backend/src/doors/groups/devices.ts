import { mountDeviceDoors, type DeviceDoorDeps } from '../../devices/doors.js';
import type { DoorGroup } from './group.js';

/** The devices doors when nothing was passed in: fail closed and loudly. */
const devicesNotConfigured: DeviceDoorDeps = {
  store: {
    register: () => Promise.reject(new Error('devices are not configured')),
    unregister: () => Promise.reject(new Error('devices are not configured')),
  },
};

/** Push tokens: register on launch, unregister on sign-out (BE.devices). */
export const devices: DoorGroup = {
  name: 'devices',
  routes: ['/v2/devices', '/v2/devices/:token'],
  mount: (router, door, deps) => mountDeviceDoors(router, door, deps.devices ?? devicesNotConfigured),
};
