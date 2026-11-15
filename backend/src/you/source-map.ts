import { z } from 'zod';
import { VIAS, viaFor } from './portrait-map.js';
import { bodyWithoutTitle, kindLabelFor, titleFor } from './source-title.js';
import type { SourceKind } from './store.js';

/** The brain's source read; added fields are harmless, malformed content is a bug. */
export const BrainSourceResponse = z.object({
  source: z.object({
    kind: z.enum(['item', 'saved']),
    id: z.string().uuid(),
    date: z.string().nullable().optional(),
    title: z.string().nullable().optional(),
    body: z.string().nullable().optional(),
    extra: z.object({
      url: z.string().nullable().optional(),
      intent: z.string().nullable().optional(),
    }).passthrough().nullable().optional(),
  }).passthrough(),
}).passthrough();
export type BrainSourceResponse = z.infer<typeof BrainSourceResponse>;

const DAY = /^\d{4}-\d{2}-\d{2}$/;

/** Contract 05 §6: one owned entry or saved link, with its full body. */
export const SourceResponse = z.object({
  source: z.object({
    source: z.object({ kind: z.enum(['entry', 'saved']), id: z.string().uuid() }).strict(),
    via: z.enum(VIAS),
    date: z.string().regex(DAY).optional(),
    title: z.string(),
    // Y.source-names (F102): the kind word for the meta line ("doc", "mail", "saved link").
    kindLabel: z.string().min(1).optional(),
    body: z.string(),
    url: z.string().optional(),
    yourReason: z.string().optional(),
  }).strict(),
}).strict();
export type SourceResponse = z.infer<typeof SourceResponse>;

/** What the owner row says about an entry: its content type and its stored title or subject. */
export interface SourceFacts { contentType?: string | null; storedTitle?: string | null }

/**
 * Pure: the owner row decides via and kind; the requested reference decides what opens.
 * Y.source-names (F102): an entry's title is its real one (the stored title or subject, else the
 * first line that says something), never its content type; a first heading that only repeats the
 * title leaves the body, since the page draws the title itself.
 */
export function mapSource(brain: BrainSourceResponse, kind: SourceKind, id: string, facts: SourceFacts = {}): SourceResponse {
  const source = brain.source;
  const via = kind === 'saved' ? 'saved' : viaFor(facts.contentType);
  const kindLabel = kindLabelFor(kind, facts.contentType);
  const body = source.body ?? '';
  const title = kind === 'saved'
    ? source.title || source.extra?.url || ''
    : titleFor({ stored: facts.storedTitle, text: body, kindLabel });
  return {
    source: {
      source: { kind, id },
      via,
      ...(source.date && DAY.test(source.date) ? { date: source.date } : {}),
      title,
      kindLabel,
      body: kind === 'saved' ? body : bodyWithoutTitle(body, title),
      ...(kind === 'saved' && source.extra?.url != null ? { url: source.extra.url } : {}),
      ...(kind === 'saved' && source.extra?.intent != null ? { yourReason: source.extra.intent } : {}),
    },
  };
}
