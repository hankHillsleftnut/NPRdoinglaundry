import { mountGoalDoors } from '../../goals/doors.js';
import type { DoorGroup } from './group.js';

export const goals: DoorGroup = {
  name: 'goals',
  routes: ['/v2/goals/read'],
  mount: (router, door, deps) => mountGoalDoors(router, door, deps.goals),
};
