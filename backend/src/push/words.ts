/**
 * What the push says and carries (change 52; contract 07 §5.2). The teaser is
 * written and checked by the brain; this file only holds the plain line for
 * when the brain does not answer, a last size check, and the payload's shape.
 */
import type { PushKind } from './schedule.js';

export interface Words { title: string; body: string }
export const WORD_LIMITS = { title: 40, body: 110 } as const;

/** The same plain line the brain answers with (brain src/notifications/teaser.ts `plainTeaser`). Names nothing. */
export function plainWords(kind: PushKind, minutes: number | null): Words {
  const n = typeof minutes === 'number' && Number.isFinite(minutes) && minutes >= 1 ? Math.round(minutes) : null;
  const what = kind === 'briefReady' ? 'brief' : 'episode';
  const about = kind === 'briefReady' ? 'your day' : 'your week';
  const length = n === null ? '' : n === 1 ? 'about a minute, ' : `about ${n} minutes, `;
  return { title: `your ${what} is ready`, body: `it's about ${about}. ${length}whenever you want it.` };
}

/** Words fit for a banner: two short single lines. Anything else is not sent. */
export function wordsFit(w: { title?: unknown; body?: unknown } | null | undefined): w is Words {
  if (!w || typeof w.title !== 'string' || typeof w.body !== 'string') return false;
  const ok = (s: string, max: number) => s.trim().length > 0 && [...s].length <= max && !/[\n\r\u0000-\u001f]/.test(s);
  return ok(w.title, WORD_LIMITS.title) && ok(w.body, WORD_LIMITS.body);
}

const SHAPE: Record<PushKind, { category: string; thread: string; link: string; relevance: number }> = {
  episodeReady: { category: 'EPISODE_READY', thread: 'episode', link: 'retrospect://episode/', relevance: 0.8 },
  briefReady: { category: 'BRIEF_READY', thread: 'brief', link: 'retrospect://brief/', relevance: 0.6 },
};

/** Contract 07 §5.2. `r.id` is the notification's own id; `r.refId` the episode or brief the tap opens. */
export function payloadFor(n: { id: string; kind: PushKind; refId: string; title: string; body: string }, sentAtMs: number): Record<string, unknown> {
  const s = SHAPE[n.kind];
  return {
    aps: {
      alert: { title: n.title, body: n.body },
      'mutable-content': 1,
      category: s.category,
      'thread-id': s.thread,
      'interruption-level': 'active',
      sound: 'default',
      'relevance-score': s.relevance,
    },
    r: { v: 2, kind: n.kind, id: n.id, refId: n.refId, link: `${s.link}${n.refId}`, sentAt: new Date(sentAtMs).toISOString() },
  };
}
