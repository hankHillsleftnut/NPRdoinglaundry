import { createHash } from 'node:crypto';
import { LIVE_INSTRUCTIONS } from './instructions.js';

/**
 * Opens a live voice session with OpenAI for one phone. The phone sends its WebRTC offer to our door, this
 * passes it to OpenAI with our key and hands back OpenAI's answer; the audio then runs straight between the
 * phone and OpenAI. The key never leaves the server.
 *
 * GPT-Live comes first (Shaurya, 4 Dec 2026), OpenAI Realtime second, behind the one LiveEngine seam:
 *   GPT-Live   POST /v1/live/sessions   JSON { session, transport: { type: 'webrtc', sdp } }
 *   Realtime   POST /v1/realtime/calls  multipart `sdp` + `session`; answers SDP, the call id in `Location`
 * Shapes read from OpenAI's docs on 24 Dec 2026. They have not been run against the real API yet.
 *
 * Nothing here logs or throws anything OpenAI said, the offer (it carries the phone's network addresses) or
 * the key: a failure is a kind and a status.
 */
export type LiveEngineName = 'gpt-live' | 'realtime';

export interface LiveSession {
  engine: LiveEngineName;
  /** OpenAI's id for the session; the server needs it to join or end the session later. */
  id: string;
  /** The SDP answer the phone finishes the connection with. */
  sdp: string;
}

export interface LiveEngine {
  readonly name: LiveEngineName;
  open(offer: string, userId: string): Promise<LiveSession>;
}

export type LiveFailureKind = 'http' | 'timeout' | 'network' | 'shape';

export class LiveEngineError extends Error {
  constructor(readonly kind: LiveFailureKind, readonly status: number | null = null) {
    super(kind === 'http' ? `live voice provider answered ${status}` : `live voice provider ${kind}`);
    this.name = 'LiveEngineError';
  }
}

export interface OpenAILiveConfig {
  apiKey: string;
  liveModel: string;
  realtimeModel: string;
  voice: string;
  fetch?: typeof fetch;
  /** How long one engine may take to answer. */
  timeoutMs?: number;
}

export const OPEN_TIMEOUT_MS = 8_000;
/** GPT-Live drops to its cheaper standby rate after this much silence; speaking wakes it. */
export const IDLE_TIMEOUT_S = 30;
const OPENAI = 'https://api.openai.com';
const SESSION_ID = /^[A-Za-z0-9_-]{1,128}$/;

/** A stable id for OpenAI's abuse checks that does not reveal ours. */
export const safetyId = (userId: string): string => createHash('sha256').update(`retrospect-live\0${userId}`).digest('hex');

function checked(engine: LiveEngineName, id: unknown, sdp: unknown): LiveSession {
  if (typeof id !== 'string' || !SESSION_ID.test(id) || typeof sdp !== 'string' || !sdp.startsWith('v=0')) throw new LiveEngineError('shape');
  return { engine, id, sdp };
}

/** The engines in the order they are tried; none without a key. */
export function openAILiveEngines(cfg: OpenAILiveConfig): LiveEngine[] {
  if (!cfg.apiKey) return [];
  const send = cfg.fetch ?? fetch;

  /** One request; the body is read under the same clock, so a stalled answer times out too. */
  async function post<T>(path: string, init: { headers?: Record<string, string>; body: string | FormData }, read: (res: Response) => Promise<T>): Promise<T> {
    const signal = AbortSignal.timeout(cfg.timeoutMs ?? OPEN_TIMEOUT_MS);
    try {
      const res = await send(`${OPENAI}${path}`, { method: 'POST', headers: { Authorization: `Bearer ${cfg.apiKey}`, ...init.headers }, body: init.body, signal });
      if (!res.ok) {
        await res.body?.cancel().catch(() => undefined);
        throw new LiveEngineError('http', res.status);
      }
      return await read(res);
    } catch (err) {
      if (err instanceof LiveEngineError) throw err;
      if (signal.aborted) throw new LiveEngineError('timeout');
      throw new LiveEngineError(err instanceof SyntaxError ? 'shape' : 'network');
    }
  }

  return [
    {
      name: 'gpt-live',
      open: (offer) => post('/v1/live/sessions', {
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          session: {
            model: cfg.liveModel,
            instructions: LIVE_INSTRUCTIONS,
            audio: { output: { voice: cfg.voice } },
            // Low gives the person more time to finish before Retro replies.
            speech_eagerness: 'low',
            idle_timeout_s: IDLE_TIMEOUT_S,
            store: false,
          },
          transport: { type: 'webrtc', sdp: offer },
        }),
      }, async (res) => {
        const body = await res.json() as { session?: { id?: unknown }; transport?: { sdp?: unknown } } | null;
        return checked('gpt-live', body?.session?.id, body?.transport?.sdp);
      }),
    },
    {
      name: 'realtime',
      open: (offer, userId) => {
        const form = new FormData();
        form.set('sdp', offer);
        form.set('session', JSON.stringify({
          type: 'realtime',
          model: cfg.realtimeModel,
          instructions: LIVE_INSTRUCTIONS,
          audio: {
            input: { turn_detection: { type: 'semantic_vad', eagerness: 'low', create_response: true, interrupt_response: true } },
            output: { voice: cfg.voice },
          },
        }));
        return post('/v1/realtime/calls', { headers: { 'OpenAI-Safety-Identifier': safetyId(userId) }, body: form }, async (res) =>
          checked('realtime', res.headers.get('location')?.split('?')[0]!.split('/').filter(Boolean).pop(), await res.text()));
      },
    },
  ];
}
