import { mountVoiceDoors } from '../../voice/doors.js';
import { MemoryLineCache } from '../../voice/lines.js';
import type { DoorGroup } from './group.js';

/** Retro's voice for short spoken lines (F338). With nothing passed in there is no voice: the door answers unavailable. */
export const voice: DoorGroup = {
  name: 'voice',
  routes: ['/v2/voice/speak'],
  mount: (router, door, deps) => mountVoiceDoors(router, door, deps.voice ?? { voice: null, cache: new MemoryLineCache() }),
};
