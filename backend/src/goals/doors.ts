import type { Router } from 'express';
import { z } from 'zod';
import type { DoorFactory } from '../doors/door.js';
import type { GoalStore, ResolvedEvidence } from './store.js';
import { assertNoVerdict } from './map.js';

const Evidence = z.object({ kind: z.string(), at: z.string().datetime(), text: z.string() });
const CheckedLine = z.object({ key: z.string(), text: z.string(), guess: z.boolean(), basedOn: z.array(Evidence) });

/**
 * What the brain stores in `goal_reads.checked` (retrospect-agent src/goals/read-check.ts, `Checked`): lines keyed by
 * line key, each `{ text, cites, guess }`, a `dropped` map of codes (never shown), and a version. Not the app's shape.
 */
export const LINE_KEYS = ['wants', 'shootingToward', 'whereTheyAre', 'couldAchieve'] as const;
const StoredLine = z.object({ text: z.string(), cites: z.array(z.string()), guess: z.boolean() }).passthrough();
export const StoredChecked = z.object({
  v: z.literal(1),
  lines: z.object(Object.fromEntries(LINE_KEYS.map((k) => [k, StoredLine.optional()])) as Record<(typeof LINE_KEYS)[number], z.ZodOptional<typeof StoredLine>>).passthrough(),
  dropped: z.record(z.string(), z.string()).optional(),
}).passthrough();

const EVIDENCE_CHARS = 140;
/** Cut at the character limit without leaving half of a surrogate pair. */
function cut(text: string): string {
  let out = '';
  for (const point of text) {
    if (out.length + point.length > EVIDENCE_CHARS) break;
    out += point;
  }
  return out;
}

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
      const row = await deps.goals.latestChecked(ctx.userId);
      if (!row || row.checked === null) return { row, evidence: new Map<string, ResolvedEvidence>() };
      const checked = StoredChecked.parse(row.checked);
      const cites = LINE_KEYS.flatMap((key) => checked.lines[key]?.cites ?? []);
      return { row, evidence: cites.length ? await deps.goals.evidence(ctx.userId, cites) : new Map<string, ResolvedEvidence>() };
    },
    map: ({ row, evidence }) => {
      if (!row || row.checked === null) return GoalsReadOut.parse({ read: null });
      const checked = StoredChecked.parse(row.checked);
      const lines = LINE_KEYS.flatMap((key) => {
        const line = checked.lines[key];
        // The verdict filter runs on the line's text, again, whatever the brain checked.
        if (!line || !assertNoVerdict(line.text)) return [];
        const basedOn = [...new Set(line.cites)].flatMap((cite) => {
          const found = evidence.get(cite);
          return found ? [{ kind: found.kind, at: found.at, text: cut(found.text) }] : [];
        });
        return [{ key, text: line.text, guess: line.guess, basedOn }];
      });
      return GoalsReadOut.parse({ read: { asOf: row.asOf, lines } });
    },
  }));
}
