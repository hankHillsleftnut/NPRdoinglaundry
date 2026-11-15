import { z } from 'zod';
import type { SignedLink } from '../briefs/map.js';
import { EpisodeSummaryOut, episodeSummary } from './map.js';
import { scriptLineSpans, type LineSpan } from './split.js';
import type { EpisodeDetailRow, NoAudioReason, Timings } from './store.js';

/**
 * One episode as contract 03 §3 shows it, legacy shape (BE3.x.ep): the
 * summary, the script as lines (paragraphs then sentences, register `craft`,
 * a start time each when the brain stored word timings, BE.episode-times),
 * no chapters, claims or "made from" until the
 * brain stores sections (BE3.0a, BE3.x.ep2), and the private audio link when
 * there is one. Pure: the door passes the row and the link in.
 */

const SOURCE_KINDS = ['entries', 'voice', 'calendar', 'health', 'steps', 'sleep', 'saved', 'watched', 'listened', 'mail', 'unknown'] as const;

export const LineOut = z.object({
  index: z.number().int().min(0),
  text: z.string().min(1),
  chapterIndex: z.number().int().min(-1),
  startSeconds: z.number().min(0).optional(),
  register: z.enum(['stated', 'asked', 'craft']),
  claimId: z.string().optional(),
}).strict();

export const ChapterOut = z.object({
  index: z.number().int().min(0),
  title: z.string(),
  startSeconds: z.number().min(0),
  claimId: z.string().optional(),
}).strict();

export const ClaimSummaryOut = z.object({
  id: z.string(),
  kind: z.enum(['pattern', 'answer', 'why', 'hypothesis', 'shift', 'goal', 'content', 'unknown']),
  register: z.enum(['stated', 'asked']),
  chapterIndex: z.number().int(),
  guessId: z.string().optional(),
}).strict();

export const EpisodeAudioOut = z.object({
  url: z.string().url(),
  expiresAt: z.string().datetime(),
  durationSeconds: z.number().min(0),
  bytes: z.number().int().positive().optional(),
  mimeType: z.literal('audio/mpeg'),
}).strict();

export const EpisodeOut = EpisodeSummaryOut.extend({
  madeFrom: z.array(z.object({ kind: z.enum(SOURCE_KINDS), count: z.number().int().positive() }).strict()),
  chapters: z.array(ChapterOut),
  lines: z.array(LineOut),
  description: z.string().optional(),
  claims: z.array(ClaimSummaryOut),
  audio: EpisodeAudioOut.optional(),
  /** The person's last feedback; never set by this door (feedback is not built yet). */
  feedback: z.object({ verdict: z.enum(['more', 'less']).nullable(), at: z.string().datetime() }).strict().optional(),
}).strict();

export const EpisodeByIdOut = z.object({ episode: EpisodeOut }).strict();

export type Episode = z.infer<typeof EpisodeOut>;
export type Line = z.infer<typeof LineOut>;

/**
 * Each line's start: the first stored word at or after the line's offset and
 * before the next line's, rounded to two decimals. All or nothing: a line
 * without a word, or starts that go backwards, and no line gets a time (a
 * half-lit player is worse than an unlit one). `timings.words` may come in
 * any order; the offsets index the same `script` the brain timed.
 */
function lineStarts(lines: readonly LineSpan[], timings: Timings): number[] | null {
  const words = [...timings.words].sort((a, b) => a[0] - b[0]);
  const starts: number[] = [];
  let w = 0;
  for (let i = 0; i < lines.length; i++) {
    const at = lines[i]!.at;
    const before = i + 1 < lines.length ? lines[i + 1]!.at : Infinity;
    while (w < words.length && words[w]![0] < at) w++;
    if (w >= words.length || words[w]![0] >= before) return null;
    const seconds = words[w]![1];
    if (starts.length > 0 && seconds < starts[starts.length - 1]!) return null;
    starts.push(seconds);
  }
  return starts.map((s) => Math.round(s * 100) / 100);
}

/**
 * The contract's legacy `lines`: every sentence of the script, in order,
 * outside any chapter; with `startSeconds` when the brain stored timings
 * that place every line (else exactly as without timings).
 */
export function legacyLines(script: string, timings: Timings | null = null): Line[] {
  const spans = scriptLineSpans(script);
  const starts = timings && spans.length > 0 ? lineStarts(spans, timings) : null;
  return spans.map(({ text }, index) => ({
    index,
    text,
    chapterIndex: -1,
    ...(starts ? { startSeconds: starts[index]! } : {}),
    register: 'craft' as const,
  }));
}

/**
 * The contract's `Episode`. `hasAudio` says whether this answer carries a link:
 * a row with a file whose link storage refused reads as words only, so the
 * app never sees `hasAudio: true` without `audio`.
 * `unknown` says the generation type had no contract name (counted in the log).
 * `audioFailed` says the row has an audio file and this answer still carries no
 * link (storage would not sign it, or its path was refused): counted in the
 * door's log as a failure, so a words-only answer that should have had audio is
 * told apart from an episode that never had any (P.load-audio, F113/B7).
 */
export function episodeResponse(
  row: EpisodeDetailRow, link: SignedLink | null, noAudio?: NoAudioReason,
): { episode: Episode; unknown: boolean; audioFailed: boolean } {
  const { summary, unknown } = episodeSummary(row);
  const lines = legacyLines(row.script, row.timings);
  return {
    episode: {
      ...summary,
      hasAudio: link !== null,
      madeFrom: [],
      chapters: [],
      lines,
      // Only when there is nothing to read along with (contract 03 §3).
      ...(lines.length === 0 && row.description ? { description: row.description } : {}),
      claims: [],
      ...(link ? { audio: { url: link.url, expiresAt: link.expiresAt, durationSeconds: summary.durationSeconds, mimeType: 'audio/mpeg' as const } } : {}),
    },
    unknown,
    audioFailed: link === null && (noAudio === 'not_signed' || noAudio === 'path_refused'),
  };
}
