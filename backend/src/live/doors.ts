import type { Router } from 'express';
import { z } from 'zod';
import type { DoorFactory } from '../doors/door.js';
import { DoorError } from '../doors/errors.js';
import { LiveEngineError, type LiveEngine, type LiveEngineName, type LiveSession } from './openai.js';

/**
 * Live voice: POST /v2/voice/live opens one real-time conversation (contract 08). Off for everyone unless the
 * switch names them (switch.ts); off, the door answers `not_found`, as if it were not there.
 *
 * Body `{ sdp }`, the phone's WebRTC offer. Answer `{ sessionId, engine, sdp, maxSeconds }`. The app cannot
 * choose the engine, the voice or the instructions. Nothing is stored, and the log line carries the estimated
 * cost and never the offer, the answer or the session id.
 *
 * Money: OpenAI bills while a session is open, and this door only sees it start, so the most the session is
 * meant to cost is counted against the person's daily cap up front. The phone ends the session at
 * `maxSeconds`. The server does not enforce that yet, which is why the switch must stay on named testers
 * until it does.
 */
export interface LiveDoorDeps {
  /** In the order they are tried; empty: no key, and the door answers unavailable. */
  engines: readonly LiveEngine[];
  allowed: (userId: string) => boolean;
  /** One content-free line when an engine fails (its name, the kind and the status only). */
  warn?: (line: string) => void;
}

export const MAX_SESSION_SECONDS = 10 * 60;
/**
 * Dollars a minute counted against the daily cap. GPT-Live is OpenAI's list price while active (24 Dec 2026).
 * Realtime is billed by the token, not the minute: this is a rough figure to be replaced by measured use.
 */
export const LIVE_USD_PER_MINUTE: Record<LiveEngineName, number> = { 'gpt-live': 0.05, realtime: 0.2 };

/** Generous: an audio offer from a phone is a few thousand characters. */
export const MAX_SDP_UNITS = 32_000;
export const LiveBody = z.object({
  sdp: z.string().max(MAX_SDP_UNITS).refine((s) => s.startsWith('v=0') && /^m=audio /m.test(s)),
}).strict();
export type LiveBody = z.infer<typeof LiveBody>;

export const LiveResponse = z.object({
  sessionId: z.string().min(1),
  engine: z.enum(['gpt-live', 'realtime']),
  sdp: z.string().min(1),
  maxSeconds: z.number().int().positive(),
}).strict();
export type LiveResponse = z.infer<typeof LiveResponse>;

/**
 * The first engine that opens. A refusal or a dropped connection moves on to the next one. A timeout does not:
 * the slow engine may have opened a session we never heard about, and a second would be paid for beside it.
 */
export async function openLive(engines: readonly LiveEngine[], offer: string, userId: string, warn?: (line: string) => void): Promise<LiveSession> {
  for (const engine of engines) {
    try {
      return await engine.open(offer, userId);
    } catch (err) {
      if (!(err instanceof LiveEngineError)) throw err;
      warn?.(`[live] ${engine.name} did not open (${err.kind}${err.status === null ? '' : `, status ${err.status}`})`);
      if (err.kind === 'timeout') throw new DoorError('upstream_timeout');
    }
  }
  throw new DoorError('upstream_unavailable');
}

export function mountLiveDoors(router: Router, door: DoorFactory, deps: LiveDoorDeps): void {
  router.post('/voice/live', door({
    name: 'voice.live',
    bucket: 'live',
    request: LiveBody,
    call: async (ctx, body) => {
      if (!deps.allowed(ctx.userId)) throw new DoorError('not_found');
      return openLive(deps.engines, body.sdp, ctx.userId, deps.warn);
    },
    map: (s): LiveResponse => ({ sessionId: s.id, engine: s.engine, sdp: s.sdp, maxSeconds: MAX_SESSION_SECONDS }),
    cost: (s) => (LIVE_USD_PER_MINUTE[s.engine] * MAX_SESSION_SECONDS) / 60,
  }));
}
