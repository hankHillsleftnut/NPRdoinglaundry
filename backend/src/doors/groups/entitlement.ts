import { mountEntitlementDoors, type EntitlementDoorDeps } from '../../entitlement/doors.js';
import type { DoorGroup } from './group.js';

/** Nothing passed in: fail closed and loudly. */
const notConfigured: EntitlementDoorDeps = {
  store: {
    apply: () => Promise.reject(new Error('the entitlement is not configured')),
    current: () => Promise.reject(new Error('the entitlement is not configured')),
  },
  verify: () => Promise.reject(new Error('the entitlement is not configured')),
  required: false,
  sandbox: false,
};

/** Has this person paid: read it, and hand over a purchase (contract 01 §8). */
export const entitlement: DoorGroup = {
  name: 'entitlement',
  routes: ['/v2/entitlement'],
  mount: (router, door, deps) => mountEntitlementDoors(router, door, deps.entitlement ?? notConfigured),
};
