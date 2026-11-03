#!/usr/bin/env node
// Writes dist/build-info.json during `npm run build` (BE.meta-sha): the commit
// being built and when. GET /v2/meta reads it so a deploy can be checked from
// outside. Never fails the build: without git and without RENDER_GIT_COMMIT the
// commit is "unknown". No secrets: a SHA and a timestamp only.
'use strict';
const { execFileSync } = require('node:child_process');
const { mkdirSync, writeFileSync } = require('node:fs');
const { join } = require('node:path');

const SHA = /^[0-9a-f]{7,40}$/;

function fromEnv() {
  const v = (process.env.RENDER_GIT_COMMIT || '').trim().toLowerCase();
  return SHA.test(v) ? v : null;
}

function fromGit() {
  try {
    const v = execFileSync('git', ['rev-parse', 'HEAD'], { cwd: __dirname, stdio: ['ignore', 'pipe', 'ignore'] }).toString().trim().toLowerCase();
    return SHA.test(v) ? v : null;
  } catch {
    return null;
  }
}

const dist = join(__dirname, '..', 'dist');
const stamp = { commit: fromEnv() || fromGit() || 'unknown', builtAt: new Date().toISOString() };
try {
  mkdirSync(dist, { recursive: true });
  writeFileSync(join(dist, 'build-info.json'), JSON.stringify(stamp) + '\n');
  console.log(`build-info: commit ${stamp.commit} built ${stamp.builtAt}`);
} catch (err) {
  console.warn(`build-info: not written (${err && err.message ? err.message : err})`);
}
