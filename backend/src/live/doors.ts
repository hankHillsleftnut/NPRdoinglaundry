import type { Router } from 'express';
import { z } from 'zod';
import type { DoorFactory } from '../doors/door.js';
import { DoorError } from '../doors/errors.js';
import { LiveEngineError, type LiveEngine, type LiveSession } from './openai.js';
import { liveCostUsd, MAX_SESSION_SECONDS } from './price.js';
import type { LiveSessions } from './sessions.js';

/**
 * Live voice: POST /v2/voice/live opens one real-time conversation (contract 08). Off for everyone unless the
 * switch names them (switch.ts); off, the door answers `not_found`, as if it were not there.
 *
 * Body `{ sdp }`, the phone's WebRTC offer. Answer `{ sessionId, engine, sdp, maxSeconds }`. The app cannot
 * choose the engine, the voice or the instructions. Nothing is stored, and the log line carries the estimated
 * cost and never the offer, the answer or the session id.
 *
 * Money: OpenAI bills while a session is open, and this door only sees it start, so the most the session may
 * cost is counted against the person's daily cap up front. The phone ends the session at `maxSeconds`; if it
 * does not, sessions.ts does, and gives back what was not used.
 */
export interface LiveDoorDeps {
  /** In the order they are tried; empty: no key, and the door answers unavailable. */
  engines: readonly LiveEngine[];
  allowed: (userId: string) => boolean;
  /** Holds each session once it is open, and ends it (sessions.ts). */
  sessions: Pick<LiveSessions, 'started'>;
  /** One content-free line when an engine fails (its name, the kind and the status only). */
  warn?: (line: string) => void;
}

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
export async function openLive(engines: readonly LiveEngine[], offer: string, userId: string, warn?: (line: string) => void): Promise<{ session: LiveSession; engine: LiveEngine }> {
  for (const engine of engines) {
    try {
      return { session: await engine.open(offer, userId), engine };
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
      const { session, engine } = await openLive(deps.engines, body.sdp, ctx.userId, deps.warn);
      deps.sessions.started(ctx.userId, session, engine);
      return session;
    },
    map: (s): LiveResponse => ({ sessionId: s.id, engine: s.engine, sdp: s.sdp, maxSeconds: MAX_SESSION_SECONDS }),
    cost: (s) => liveCostUsd(s.engine, MAX_SESSION_SECONDS),
  }));
}
