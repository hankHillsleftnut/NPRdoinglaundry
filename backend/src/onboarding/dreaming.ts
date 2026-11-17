import { z } from 'zod';

/**
 * GET /v2/onboarding/dreaming (change 48, F243 E1, F260): the getting-ready
 * page's thinking-aloud lines, from the brain's first read of the person's
 * calendar and mail (brain src/onboarding/dreaming.ts, where every line passes
 * the change 52 teaser checks). The door passes them through and checks the
 * shape once more, so nothing the app shows can be longer, louder or other
 * than the brain's rules allow: a line that fails here is dropped, counted,
 * and never logged.
 */
export const DREAM_LINE_MAX = 72;

/** What the brain answers. */
export interface AgentDreaming {
  lines?: unknown;
  sources?: unknown;
  reading?: unknown;
}

export const DreamLine = z.object({ id: z.string(), text: z.string() }).strict();
export const DreamingResponse = z.object({
  lines: z.array(DreamLine),
  sources: z.array(z.enum(['calendar', 'mail'])),
  reading: z.boolean(),
}).strict();
export type DreamingResponse = z.infer<typeof DreamingResponse>;

const ID = /^[0-9a-f]{8,64}$/;

/** Pure: a line as the app may show it, or null. Lowercase, one line, no '!', no emoji, no markup, no '@', short. */
export function shownLine(raw: unknown): { id: string; text: string } | null {
  if (!raw || typeof raw !== 'object') return null;
  const { id, text } = raw as { id?: unknown; text?: unknown };
  if (typeof id !== 'string' || !ID.test(id) || typeof text !== 'string') return null;
  const t = text.trim();
  if (!t || [...t].length > DREAM_LINE_MAX) return null;
  if (t !== t.toLowerCase() || /[\n\r!@#*_<>{}[\]]|https?:|\p{Extended_Pictographic}/u.test(t)) return null;
  return { id, text: t };
}

/** Pure: the brain's answer as the contract says it, and how many lines were dropped. */
export function mapDreaming(r: AgentDreaming): { body: DreamingResponse; dropped: number } {
  const raw = Array.isArray(r.lines) ? r.lines : [];
  const lines: DreamingResponse['lines'] = [];
  const ids = new Set<string>();
  for (const l of raw) {
    const line = shownLine(l);
    if (line && !ids.has(line.id)) {
      ids.add(line.id);
      lines.push(line);
    }
  }
  const sources = (Array.isArray(r.sources) ? r.sources : []).filter((s): s is 'calendar' | 'mail' => s === 'calendar' || s === 'mail');
  return { body: { lines, sources: [...new Set(sources)], reading: r.reading === true }, dropped: raw.length - lines.length };
}
