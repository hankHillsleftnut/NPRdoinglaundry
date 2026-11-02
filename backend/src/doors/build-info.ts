import { readFileSync } from 'node:fs';
import { join } from 'node:path';

/**
 * Which commit this server runs (BE.meta-sha): `GET /v2/meta` carries it so a
 * deploy can be checked from outside, by the stamp, never by guessing.
 *
 * `commit` comes from `RENDER_GIT_COMMIT` (Render sets it on every deploy),
 * else from `dist/build-info.json` (scripts/write-build-info.cjs writes it
 * during `npm run build`), else `unknown`. `builtAt` comes from that file only,
 * else `unknown`. Both are checked to a shape: a value that is not a hex SHA or
 * an ISO instant is `unknown` rather than something the page would have to
 * trust. Nothing here is a secret, and nothing is read from the request.
 */
export interface BuildInfo {
  /** The full git SHA (7-40 hex), or `unknown`. */
  commit: string;
  /** When the build ran, UTC ISO with a `Z`, or `unknown`. */
  builtAt: string;
}

export const UNKNOWN_BUILD: BuildInfo = { commit: 'unknown', builtAt: 'unknown' };

const SHA = /^[0-9a-f]{7,40}$/;
const INSTANT = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,3})?Z$/;

/** The written stamp's path: beside dist/ (this file compiles to dist/doors/). */
export function defaultBuildInfoPath(): string {
  return join(__dirname, '..', 'build-info.json');
}

export function commitOf(value: unknown): string {
  if (typeof value !== 'string') return 'unknown';
  const v = value.trim().toLowerCase();
  return SHA.test(v) ? v : 'unknown';
}

export function builtAtOf(value: unknown): string {
  if (typeof value !== 'string') return 'unknown';
  const v = value.trim();
  return INSTANT.test(v) && !Number.isNaN(Date.parse(v)) ? v : 'unknown';
}

/** The stamp file, if there is one that reads; never throws. */
function readStampFile(path: string): Partial<Record<keyof BuildInfo, unknown>> {
  try {
    const parsed: unknown = JSON.parse(readFileSync(path, 'utf8'));
    return parsed !== null && typeof parsed === 'object' ? (parsed as Partial<Record<keyof BuildInfo, unknown>>) : {};
  } catch {
    return {};
  }
}

/**
 * The running build. `env` and `path` are parameters so a test can pass its
 * own; the server passes nothing.
 */
export function readBuildInfo(env: NodeJS.ProcessEnv = process.env, path: string = defaultBuildInfoPath()): BuildInfo {
  const stamp = readStampFile(path);
  const fromEnv = commitOf(env.RENDER_GIT_COMMIT);
  return {
    commit: fromEnv !== 'unknown' ? fromEnv : commitOf(stamp.commit),
    builtAt: builtAtOf(stamp.builtAt),
  };
}
