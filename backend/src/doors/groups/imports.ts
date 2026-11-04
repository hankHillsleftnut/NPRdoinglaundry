import { mountImportDoors } from '../../imports/doors.js';
import type { ImportStore } from '../../imports/store.js';
import type { DoorGroup } from './group.js';

const importsNotConfigured: ImportStore = {
  create: async () => { throw new Error('imports are not configured'); },
  find: async () => { throw new Error('imports are not configured'); },
  markUploaded: async () => { throw new Error('imports are not configured'); },
  findByDigest: async () => { throw new Error('imports are not configured'); },
};
export const imports: DoorGroup = {
  name: 'imports',
  routes: ['/v2/imports', '/v2/imports/:id', '/v2/imports/:id/complete'],
  mount: (router, door, deps) => mountImportDoors(router, door, deps.imports ?? { imports: importsNotConfigured }),
};
