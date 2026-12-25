import { listedFor } from '../sources/connect.js';

/**
 * Who may open a live voice session. Off for everyone until one of these is set in the environment:
 *   LIVE_VOICE_USERS  user ids, comma-separated: those people only (how it is tested on one phone first);
 *   LIVE_VOICE=true   everyone past the invite gate.
 * Read at call time. Unsetting both turns the feature off again: the change restarts the server, which ends
 * the sessions that are open (sessions.ts), and no new one starts.
 */
export const LIVE_VOICE_SWITCH = 'LIVE_VOICE';

export function liveVoiceAllowed(userId: string, env: NodeJS.ProcessEnv = process.env): boolean {
  return env[LIVE_VOICE_SWITCH] === 'true' || listedFor(LIVE_VOICE_SWITCH, userId, env);
}
