import { createHash } from 'node:crypto';
import { mapWithConcurrency, SpeechProviderError, synthesizeSpeech, type SynthOptions } from '../services/speech-synth.js';

/**
 * F338 (founder, 16 Nov): "why is it using iPhone TTS? It should be using 11 Labs ... a real voice." Retro's
 * short spoken lines (onboarding's questions, its reflections, "take your time.") are made here, through the
 * same ElevenLabs client the old /speech route used (services/speech-synth.ts), with a fast model so a line
 * starts within a breath.
 *
 * - The key and the voice come from the environment only (ELEVENLABS_API_KEY; RETRO_VOICE_ID, else
 *   ELEVENLABS_VOICE_ID). Neither is in code, a log line or an answer. Without both the door says it is
 *   unavailable and the app shows the words silently (it never falls back to the phone's own voice).
 * - Lines the app marks `fixed` (the questions and Retro's stock lines: the same words for everyone) are kept
 *   in memory by the hash of voice + model + text, so they are paid for once per server start, not per person.
 *   A reflection is about one person's answer: it is never kept.
 * - One line failing leaves the others: its clip is null, the app shows that line silently.
 * - Nothing said is logged: a failure logs its kind and status only.
 */

/** One spoken line: a question or a reflection, never a script. */
export const MAX_LINE_UNITS = 300;
/** One request: every fixed line of the first run at once (5 questions + Retro's stock lines), with room. */
export const MAX_LINES = 16;
/**
 * A short line on the fast model answers in well under a second. The app gives one line 4 s on the wire
 * (`VoiceTiming.voiceFetchTimeout`) and shows the words after 2.5 s; the server gives up first, so nothing is
 * synthesized, and paid for, that the app has already stopped waiting for (review PR #414 L3).
 */
export const LINE_TIMEOUT_MS = 3_500;
export const LINE_CONCURRENCY = 4;
/** The fast model (ElevenLabs Flash v2.5); RETRO_VOICE_MODEL overrides it. */
export const DEFAULT_LINE_MODEL = 'eleven_flash_v2_5';
/**
 * An estimate for the per-person spend cap, in dollars per 1,000 characters synthesized, set high on purpose
 * (list prices for the fast models are below it) so the voice can't slip under the cap.
 */
export const VOICE_USD_PER_1K_CHARS = 0.15;

/** Makes one line's audio (MP3). Throws on any failure. */
export interface LineVoice {
  /** Names the voice and model without revealing them: part of the cache key. */
  readonly tag: string;
  /** `timeoutMs`: give up (and abort the provider call) sooner than the usual line timeout. */
  say(text: string, timeoutMs?: number): Promise<Buffer>;
}

export interface LineVoiceConfig {
  apiKey: string;
  voiceId: string;
  model: string;
  fetch?: typeof fetch;
  setTimer?: SynthOptions['setTimer'];
  timeoutMs?: number;
}

/** The ElevenLabs voice, or null when the key or the voice id is missing (the door then answers unavailable). */
export function elevenLabsLineVoice(cfg: LineVoiceConfig): LineVoice | null {
  if (!cfg.apiKey || !cfg.voiceId) return null;
  const opts: SynthOptions = {
    apiKey: cfg.apiKey, voiceId: cfg.voiceId, model: cfg.model || DEFAULT_LINE_MODEL,
    maxCharsPerRequest: MAX_LINE_UNITS, timeoutMs: cfg.timeoutMs ?? LINE_TIMEOUT_MS, concurrency: 1,
    ...(cfg.fetch ? { fetch: cfg.fetch } : {}), ...(cfg.setTimer ? { setTimer: cfg.setTimer } : {}),
  };
  return {
    tag: createHash('sha256').update(`${opts.voiceId}\0${opts.model}`).digest('hex').slice(0, 16),
    say: (text, timeoutMs) => synthesizeSpeech(text, timeoutMs === undefined ? opts : { ...opts, timeoutMs: Math.min(opts.timeoutMs, timeoutMs) }),
  };
}

export interface LineCache {
  get(key: string): Buffer | undefined;
  set(key: string, audio: Buffer): void;
}

/** Fixed lines in memory, least recently used out first; bounded by count and by bytes. */
export class MemoryLineCache implements LineCache {
  private readonly clips = new Map<string, Buffer>();
  private bytes = 0;
  constructor(private readonly maxClips = 200, private readonly maxBytes = 24 * 1024 * 1024) {}

  get(key: string): Buffer | undefined {
    const clip = this.clips.get(key);
    if (!clip) return undefined;
    this.clips.delete(key);
    this.clips.set(key, clip);
    return clip;
  }

  set(key: string, audio: Buffer): void {
    if (audio.length > this.maxBytes) return;
    const old = this.clips.get(key);
    if (old) {
      this.bytes -= old.length;
      this.clips.delete(key);
    }
    this.clips.set(key, audio);
    this.bytes += audio.length;
    for (const [oldest, clip] of this.clips) {
      if (this.clips.size <= this.maxClips && this.bytes <= this.maxBytes) break;
      this.clips.delete(oldest);
      this.bytes -= clip.length;
    }
  }

  get size(): number {
    return this.clips.size;
  }
}

export function lineKey(tag: string, text: string): string {
  return createHash('sha256').update(`${tag}\0${text}`).digest('hex');
}

export interface SpokenLines {
  /** One per line asked for, in order; null where the voice failed. */
  clips: (Buffer | null)[];
  /** Characters sent to the provider (cache hits cost nothing): what the spend estimate is made from. */
  synthChars: number;
  failures: number;
  /** The first failure's kind and status, for one content-free log line. */
  firstFailure: string | null;
}

export async function speakLines(lines: string[], fixed: boolean | ((text: string) => boolean), deps: { voice: LineVoice; cache: LineCache; concurrency?: number; timeoutMs?: number }): Promise<SpokenLines> {
  let synthChars = 0;
  let failures = 0;
  let firstFailure: string | null = null;
  // The same line twice in one request is made once.
  const made = new Map<string, Promise<Buffer | null>>();
  const one = (text: string): Promise<Buffer | null> => {
    const key = lineKey(deps.voice.tag, text);
    const cached = deps.cache.get(key);
    if (cached) return Promise.resolve(cached);
    let pending = made.get(key);
    if (!pending) {
      synthChars += text.length;
      pending = deps.voice.say(text, deps.timeoutMs).then((audio) => {
        if (audio.length === 0) throw new SpeechProviderError('http', 200, 'empty audio');
        if (typeof fixed === 'function' ? fixed(text) : fixed) deps.cache.set(key, audio);
        return audio;
      }).catch((err: unknown) => {
        failures++;
        firstFailure ??= err instanceof SpeechProviderError ? `${err.kind}, status ${err.status ?? 'none'}` : 'unexpected';
        return null;
      });
      made.set(key, pending);
    }
    return pending;
  };
  const clips = await mapWithConcurrency(lines, deps.concurrency ?? LINE_CONCURRENCY, one);
  return { clips, synthChars, failures, firstFailure };
}
