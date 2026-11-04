import { z } from 'zod';
import { VIAS, viaFor } from './portrait-map.js';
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
    body: z.string(),
    url: z.string().optional(),
    yourReason: z.string().optional(),
  }).strict(),
}).strict();
export type SourceResponse = z.infer<typeof SourceResponse>;

/** Pure: the owner row decides via; the requested reference decides what opens. */
export function mapSource(brain: BrainSourceResponse, kind: SourceKind, id: string, contentType?: string | null): SourceResponse {
  const source = brain.source;
  const via = kind === 'saved' ? 'saved' : viaFor(contentType);
  const title = kind === 'saved'
    ? source.title || source.extra?.url || ''
    : via === 'unknown' ? (source.title ?? '').toLowerCase() : via;
  return {
    source: {
      source: { kind, id },
      via,
      ...(source.date && DAY.test(source.date) ? { date: source.date } : {}),
      title,
      body: source.body ?? '',
      ...(kind === 'saved' && source.extra?.url != null ? { url: source.extra.url } : {}),
      ...(kind === 'saved' && source.extra?.intent != null ? { yourReason: source.extra.intent } : {}),
    },
  };
}
