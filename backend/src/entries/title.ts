import type { AgentDoorClient } from '../doors/agent.js';
import { AgentCallError } from '../doors/errors.js';
import { MAX_TITLE_UNITS, SENT_TYPES } from './doors.js';
import type { EntryStore } from './store.js';

/**
 * A new entry's short title (J.titles, change 8): asked of the brain after the
 * send has answered, stored on the entry when one comes back. Like the hand-off
 * to ingest, it can never fail the send or change the entry's words or reading
 * state: any failure (the brain unreachable, the spend cap, a brain or database
 * that doesn't have titles yet) leaves the entry with no title, and the app
 * shows the person's first words instead.
 *
 * The brain answers { title: string | null }: null when there is too little to
 * name or nothing it wrote passed its own check. What comes back is checked
 * again here only for shape; the words are the brain's to judge.
 */
export interface TitleHandOffDeps {
  agent: Pick<AgentDoorClient, 'post'>;
  entries: Pick<EntryStore, 'setTitle'>;
  /** Counts and codes only: never the entry's words, the title, or an id. */
  log?: (line: string) => void;
  /** When the work runs; `setImmediate` by default (after the response). Tests run it at once. */
  defer?: (work: () => void) => void;
}

/** How long the brain gets: one or two calls to a small model. */
export const TITLE_TIMEOUT_MS = 20_000;

export type TitleOutcome = 'set' | 'kept' | 'none' | 'not_found' | 'invalid' | 'no_store' | 'brain_failed' | 'store_failed';

/** Asks for the title and stores it. Never throws. */
export async function writeEntryTitle(deps: TitleHandOffDeps, userId: string, entryId: string, text: string): Promise<TitleOutcome> {
  if (!deps.entries.setTitle) return 'no_store';
  let title: unknown;
  try {
    ({ title } = await deps.agent.post<{ title?: unknown }>('/titles', { userId, messages: [text] }, { timeoutMs: TITLE_TIMEOUT_MS, retry: 'none' }));
  } catch (err) {
    const why = err instanceof AgentCallError ? (err.failure.kind === 'http' ? `http_${err.failure.status}` : err.failure.kind) : 'unknown';
    deps.log?.(`[entry-title] brain_failed (${why})`);
    return 'brain_failed';
  }
  if (typeof title !== 'string') return 'none';
  const clean = title.replace(/\s+/g, ' ').trim();
  if (clean.length < 1 || clean.length > MAX_TITLE_UNITS) return 'invalid';
  try {
    return await deps.entries.setTitle({ userId, id: entryId, types: SENT_TYPES, title: clean, source: 'auto' });
  } catch {
    deps.log?.('[entry-title] store_failed');
    return 'store_failed';
  }
}

/** The door's `startTitle`: the same work, off the request's path. */
export function makeStartTitle(deps: TitleHandOffDeps): (userId: string, entryId: string, text: string) => void {
  const defer = deps.defer ?? ((work) => { setImmediate(work); });
  return (userId, entryId, text) => {
    defer(() => { void writeEntryTitle(deps, userId, entryId, text).catch(() => undefined); });
  };
}
