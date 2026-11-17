import type { Router } from 'express';
import { z } from 'zod';
import type { DoorFactory } from '../doors/door.js';
import { DoorError } from '../doors/errors.js';
import { DONT_KNOW_REFLECTION, NEUTRAL_REFLECTIONS } from '../onboarding/reflect.js';
import { MAX_LINES, MAX_LINE_UNITS, VOICE_USD_PER_1K_CHARS, speakLines, type LineCache, type LineVoice, type SpokenLines } from './lines.js';

/**
 * Retro's voice (F338): POST /v2/voice/speak turns up to 16 short lines into audio in a real voice
 * (voice/lines.ts). Signed-in people past the invite gate only; its own `voice` bucket (30 a minute, 200 an hour:
 * one onboarding with room, and never in the expensive doors' way) and the per-person daily spend cap, with each call's estimated cost recorded. The app asks for every fixed
 * line of the first run in one request before the first question, then one request per reflection.
 *
 * Body `{ lines: [text], fixed?: boolean }`; `fixed` marks lines that are the same for everyone (the server may
 * keep their audio in memory). The server's own stock reflections (reflect.ts's neutral lines) are the same for
 * everyone too, so they are kept whatever the app says. Answer `{ format: "mp3", clips: [{ audio: base64 | null }] }`, one per line in
 * order; null where that line could not be voiced (the app shows it silently, never the phone's own voice).
 * No voice configured, or every line failing: `upstream_unavailable`. The log line carries counts and the
 * estimated cost only: never a word, the key or the voice.
 */
export interface VoiceDoorDeps {
  /** Null: ELEVENLABS_API_KEY or the voice id is not set. */
  voice: LineVoice | null;
  cache: LineCache;
  /** One content-free line when a line fails (kind and status only). */
  warn?: (line: string) => void;
}

/** The reflect door's fixed lines: said to many people, so made once (review PR #414 M3). */
const STOCK_LINES: ReadonlySet<string> = new Set([...NEUTRAL_REFLECTIONS, DONT_KNOW_REFLECTION]);

const control = /[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/;
const Line = z.string().trim().min(1).max(MAX_LINE_UNITS).refine((s) => !control.test(s));
export const SpeakBody = z.object({
  lines: z.array(Line).min(1).max(MAX_LINES),
  fixed: z.boolean().optional(),
}).strict();
export type SpeakBody = z.infer<typeof SpeakBody>;

export const SpeakResponse = z.object({
  format: z.literal('mp3'),
  clips: z.array(z.object({ audio: z.string().nullable() }).strict()),
}).strict();
export type SpeakResponse = z.infer<typeof SpeakResponse>;

/**
 * One line in Retro's voice for another door (F371: the reflect door answers with its line's audio). The same
 * voice, cache and stock-line rule as the voice door; never throws, never logs a word.
 */
export function lineSpeaker(deps: VoiceDoorDeps): (line: string, budgetMs?: number) => Promise<{ audio: Buffer | null; usd: number }> {
  return async (line, budgetMs) => {
    if (!deps.voice || line.length > MAX_LINE_UNITS) return { audio: null, usd: 0 };
    // `budgetMs`: the provider call is aborted when it runs out, so nothing is voiced after the caller has gone
    const spoken = await speakLines([line], (text) => STOCK_LINES.has(text), { voice: deps.voice, cache: deps.cache, ...(budgetMs === undefined ? {} : { timeoutMs: budgetMs }) });
    if (spoken.firstFailure) deps.warn?.(`[voice] a reflection could not be voiced (${spoken.firstFailure})`);
    return { audio: spoken.clips[0] ?? null, usd: (spoken.synthChars * VOICE_USD_PER_1K_CHARS) / 1000 };
  };
}

export function mountVoiceDoors(router: Router, door: DoorFactory, deps: VoiceDoorDeps): void {
  router.post('/voice/speak', door({
    name: 'voice.speak',
    bucket: 'voice',
    request: SpeakBody,
    call: async (_ctx, body): Promise<SpokenLines> => {
      if (!deps.voice) throw new DoorError('upstream_unavailable');
      const spoken = await speakLines(body.lines, (text) => body.fixed === true || STOCK_LINES.has(text), { voice: deps.voice, cache: deps.cache });
      if (spoken.firstFailure) deps.warn?.(`[voice] ${spoken.failures} of ${body.lines.length} lines failed (${spoken.firstFailure})`);
      if (spoken.clips.every((clip) => clip === null)) throw new DoorError('upstream_unavailable');
      return spoken;
    },
    map: (r): SpeakResponse => ({ format: 'mp3', clips: r.clips.map((clip) => ({ audio: clip ? clip.toString('base64') : null })) }),
    cost: (r) => (r.synthChars * VOICE_USD_PER_1K_CHARS) / 1000,
    logCounts: (r) => ({
      events: r.clips.length,
      sizeBytes: r.clips.reduce((sum, clip) => sum + (clip?.length ?? 0), 0),
      ...(r.failures ? { failures: r.failures } : {}),
    }),
  }));
}
