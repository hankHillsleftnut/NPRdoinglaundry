import type { LiveEngineName } from './openai.js';

/** The longest one live session may run. */
export const MAX_SESSION_SECONDS = 10 * 60;

/**
 * Dollars a minute counted against the daily cap. GPT-Live is OpenAI's list price while active (24 Dec 2026);
 * its quieter standby time costs less, so this never counts too little. Realtime is billed by the token, not
 * the minute: a rough figure, to be replaced by measured use.
 */
export const LIVE_USD_PER_MINUTE: Record<LiveEngineName, number> = { 'gpt-live': 0.05, realtime: 0.2 };

export const liveCostUsd = (engine: LiveEngineName, seconds: number): number => (LIVE_USD_PER_MINUTE[engine] * seconds) / 60;
