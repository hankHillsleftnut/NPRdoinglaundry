import type { Router } from 'express';
import { z } from 'zod';
import type { DoorFactory } from '../doors/door.js';
import type { GoalStore } from './store.js';
import { assertNoVerdict } from './map.js';

const Evidence = z.object({ kind: z.string(), at: z.string().datetime(), text: z.string() });
const CheckedLine = z.object({ key: z.string(), text: z.string(), guess: z.boolean(), basedOn: z.array(Evidence) });
const CheckedRead = z.object({ lines: z.array(CheckedLine) });

export const GoalsReadOut = z.object({
  read: z.object({
    asOf: z.string().datetime(),
    lines: z.array(CheckedLine.extend({
      text: z.string().refine(assertNoVerdict),
      basedOn: z.array(Evidence.extend({ text: z.string().max(140) }).strict()),
    }).strict()),
  }).strict().nullable(),
}).strict();

export interface GoalDoorDeps { goals: GoalStore }

/** V1 reads only the checker's surviving lines, without calling the brain. */
export function mountGoalDoors(router: Router, door: DoorFactory, deps?: GoalDoorDeps): void {
  router.get('/goals/read', door({
    name: 'goals.read',
    bucket: 'read',
    request: z.object({}).strict(),
    call: async (ctx) => {
      if (!deps) throw new Error('goals store unavailable');
      return deps.goals.latestChecked(ctx.userId);
    },
    map: (row) => {
      if (!row || row.checked === null) return GoalsReadOut.parse({ read: null });
      const checked = CheckedRead.parse(row.checked);
      const lines = checked.lines.filter(line => assertNoVerdict(line.text)).map(line => ({
        ...line,
        basedOn: line.basedOn.map(source => ({ ...source, text: source.text.slice(0, 140) })),
      }));
      return GoalsReadOut.parse({ read: { asOf: row.asOf, lines } });
    },
  }));
}
