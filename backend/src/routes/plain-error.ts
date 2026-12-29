import { captureException } from '../services/telemetry.js';

/**
 * What an old route tells the caller when we fail: the plain sentence, never the error's own words, which
 * can name tables, columns, providers and stored values (SEC-36). The error itself goes to the error
 * tracker, which scrubs it; the log line says only where and what kind.
 */
export function plainError(route: string, err: unknown, message: string): string {
  console.error(`[${route}] ${message} (${err instanceof Error ? err.name : typeof err})`);
  captureException(err, { door: route });
  return message;
}
