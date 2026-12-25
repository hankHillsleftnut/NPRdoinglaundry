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
 *
 * Ending one:
 *   GPT-Live   a second, server-side WebSocket to the session. It is held open from the start: it is the only
 *              thing that says when the session ended and how many seconds it used.
 *   Realtime   POST /v1/realtime/calls/{id}/hangup. It does not say how long the call was.
 * Shapes read from OpenAI's docs on 24 Dec 2026. They have not been run against the real API yet.
 *
 * GPT-Live's server connection also carries the words of the talk. They are dropped unread.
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
  /** Follows an open session. `ended` is called at most once, with the seconds it used, or null if unknown. */
  hold(id: string, ended: (seconds: number | null) => void): LiveHold;
}

export interface LiveHold {
  /** Asks for the session to end: true once it has, false when that could not be confirmed (it can be asked again). */
  end(): Promise<boolean>;
}

/** The part of a WebSocket this uses. */
export interface LiveSocket {
  send(data: string): void;
  close(): void;
  addEventListener(type: 'open' | 'close' | 'error', run: () => void): void;
  addEventListener(type: 'message', run: (event: { data: unknown }) => void): void;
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
  /** Opens a WebSocket with these headers; Node's own by default. */
  connect?: (url: string, headers: Record<string, string>) => LiveSocket;
  /** How long one engine may take to answer. */
  timeoutMs?: number;
  /** How long one try at ending may take. */
  endTimeoutMs?: number;
}

export const OPEN_TIMEOUT_MS = 8_000;
/** How long one try at ending a session may take. */
export const END_TIMEOUT_MS = 5_000;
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

/** Node's WebSocket takes headers as an option the shared web types leave out. */
export const nodeSocket = (url: string, headers: Record<string, string>): LiveSocket =>
  new (WebSocket as unknown as new (url: string, options: { headers: Record<string, string> }) => LiveSocket)(url, { headers });

/** The seconds in GPT-Live's usage; null when it is not a sensible number. */
function usedSeconds(event: { usage?: { seconds?: unknown } | null }): number | null {
  const seconds = event.usage?.seconds;
  return typeof seconds === 'number' && Number.isFinite(seconds) && seconds >= 0 ? seconds : null;
}

/** Follows one GPT-Live session over its server-side WebSocket. */
function holdGptLive(connect: () => LiveSocket, ended: (seconds: number | null) => void, timeoutMs: number): LiveHold {
  let over = false;
  let lastSeconds: number | null = null;
  let line: { socket: LiveSocket; ready: Promise<boolean> } | null = null;
  /** The try at ending that is waiting for OpenAI to confirm. */
  let confirmed: (() => void) | null = null;

  function attach(): { socket: LiveSocket; ready: Promise<boolean> } {
    const socket = connect();
    const ready = new Promise<boolean>((resolve) => {
      socket.addEventListener('open', () => resolve(true));
      const lost = () => {
        resolve(false);
        if (line?.socket === socket) line = null;
      };
      socket.addEventListener('close', lost);
      socket.addEventListener('error', lost);
    });
    socket.addEventListener('message', ({ data }) => {
      // Only two kinds of event matter here; everything else (the words, the audio) is not even parsed.
      if (over || typeof data !== 'string' || !/"session\.(closed|usage\.updated)"/.test(data)) return;
      let event: { type?: unknown; usage?: { seconds?: unknown } | null };
      try {
        event = JSON.parse(data) as typeof event;
      } catch {
        return;
      }
      if (event.type === 'session.usage.updated') lastSeconds = usedSeconds(event) ?? lastSeconds;
      if (event.type !== 'session.closed') return;
      over = true;
      ended(usedSeconds(event) ?? lastSeconds);
      confirmed?.();
      socket.close();
    });
    return { socket, ready };
  }

  const tryAttach = () => {
    try {
      line = attach();
    } catch {
      line = null;
    }
  };
  tryAttach();

  return {
    async end() {
      if (over) return true;
      if (!line) tryAttach();
      const current = line;
      if (!current) return false;
      let timer: ReturnType<typeof setTimeout> | undefined;
      const late = new Promise<false>((resolve) => { timer = setTimeout(() => resolve(false), timeoutMs); });
      try {
        if (!(await Promise.race([current.ready, late]))) return over;
        if (over) return true;
        const done = new Promise<true>((resolve) => { confirmed = () => resolve(true); });
        current.socket.send('{"type":"session.close"}');
        return await Promise.race([done, late]);
      } catch {
        return over;
      } finally {
        clearTimeout(timer);
        confirmed = null;
      }
    },
  };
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

  const connect = cfg.connect ?? nodeSocket;

  return [
    {
      name: 'gpt-live',
      hold: (id, ended) => holdGptLive(
        () => connect(`wss://api.openai.com/v1/live/sessions/${id}/attach`, { Authorization: `Bearer ${cfg.apiKey}` }),
        ended,
        cfg.endTimeoutMs ?? END_TIMEOUT_MS,
      ),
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
      hold: (id) => ({
        end: async () => {
          try {
            const res = await send(`${OPENAI}/v1/realtime/calls/${id}/hangup`, {
              method: 'POST', headers: { Authorization: `Bearer ${cfg.apiKey}` }, signal: AbortSignal.timeout(cfg.endTimeoutMs ?? END_TIMEOUT_MS),
            });
            await res.body?.cancel().catch(() => undefined);
            // 404: the phone hung up first.
            return res.ok || res.status === 404;
          } catch {
            return false;
          }
        },
      }),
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
