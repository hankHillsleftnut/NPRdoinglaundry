/**
 * #39 (F255, option A): the link page `/i/:code` carries the code with a copy button, the three steps
 * (TestFlight, the beta, `retrospect://invite/<code>`) and a Smart App Banner once there is an App Store id.
 * The no-leak rules stay: a live page and a neutral one differ only in the inviter's first name, every
 * well-formed code costs exactly one lookup (capped ones too), nothing is logged, everything is escaped.
 */
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { createServer } from 'node:http';
import type { AddressInfo } from 'node:net';
import test from 'node:test';
import express from 'express';
import { COPY_SCRIPT, createPublicInviteRouter, LINK_PAGE_CSP, linkPage, TESTFLIGHT_URL } from '../src/invites/public.js';
import { hashCode, displayCode } from '../src/invites/codes.js';
import { MemoryLimiter } from '../src/doors/limits.js';
import { MemoryInviteAttempts } from '../src/invites/attempts.js';
import type { InviteStore } from '../src/invites/store.js';

const LIVE = 'K7QM2XPA';
const UNKNOWN = 'ABCD2345';
const T0 = Date.parse('2026-11-14T09:00:00.000Z');

/** A store that knows one live code, and counts every lookup. */
function store() {
  const looked: string[] = [];
  const invites = {
    face: async (codeHash: string) => {
      looked.push(codeHash);
      return codeHash === hashCode(LIVE)
        ? { live: true as const, face: { from: 'ana', kind: 'member' as const, serial: 7, createdAt: new Date(T0).toISOString() } }
        : { live: false as const };
    },
  } as unknown as InviteStore;
  return { invites, looked };
}

async function serve(opts: { attempts?: MemoryInviteAttempts; appUrl?: string | null; appStoreId?: string | null } = {}) {
  const { invites, looked } = store();
  const logged: unknown[] = [];
  const bugs: unknown[] = [];
  const app = express();
  app.use(createPublicInviteRouter({
    invites, limiter: new MemoryLimiter(), attempts: opts.attempts ?? new MemoryInviteAttempts(), now: () => T0,
    log: { door: (line) => { logged.push(line); } }, reportBug: (err) => { bugs.push(err); },
    appUrl: opts.appUrl ?? 'https://testflight.apple.com/join/AbCdEf12', baseUrl: 'https://links.example', appStoreId: opts.appStoreId ?? null,
    teamId: 'ABCDE12345', bundleId: 'com.shauryanarang.Retrospect',
  }));
  const server = createServer(app);
  await new Promise<void>((r) => server.listen(0, '127.0.0.1', r));
  const url = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  const get = async (path: string) => {
    const res = await fetch(url + path);
    return { res, body: await res.text() };
  };
  return { get, looked, logged, bugs, close: () => new Promise<void>((r) => server.close(() => r())) };
}

/** Every spelling of the code on a page, made one word, so two codes' pages compare. */
const blank = (page: string, code: string) => page.replaceAll(displayCode(code), 'CODE').replaceAll(code, 'CODE');

test('a well-formed code: the code, a copy link, the three steps and the open-the-app button', () => {
  const page = linkPage({ code: LIVE, from: 'ana', appUrl: 'https://testflight.apple.com/join/AbCdEf12', baseUrl: 'https://links.example' });
  assert.ok(page.includes('ana saved you a place on retrospect.'));
  assert.ok(page.includes(displayCode(LIVE)), 'the code, grouped');
  assert.ok(page.includes(`data-copy="https://links.example/i/${LIVE}"`), 'the copy button copies the whole link');
  assert.ok(page.includes(`href="${TESTFLIGHT_URL}"`), 'step 1: get testflight');
  assert.ok(page.includes('href="https://testflight.apple.com/join/AbCdEf12"'), 'step 2: the beta');
  assert.ok(page.includes(`href="retrospect://invite/${LIVE}"`), 'step 3: open retrospect');
  assert.ok(page.includes('tap this after it installs'), 'with the note to tap it after installing');
  assert.ok(page.includes(`<script>${COPY_SCRIPT}</script>`), 'one small inline script');
  assert.ok(page.includes('prefers-color-scheme:dark'), 'light and dark');
  assert.equal(/https?:\/\/(?!links\.example|testflight\.apple\.com|apps\.apple\.com)/.test(page), false, 'no external assets');
  assert.equal(page.includes('apple-itunes-app'), false, 'no banner without an App Store id');
});

test('no code in the link: the steps without a code, no copy button, no script, no app button', () => {
  const page = linkPage({ code: null, from: null, appUrl: null });
  assert.ok(page.includes('a place on retrospect.'));
  assert.equal(page.includes('data-copy'), false);
  assert.equal(page.includes('<script'), false);
  assert.equal(page.includes('retrospect://'), false);
  assert.ok(page.includes('enter the code from your invite'));
  assert.ok(page.includes('from the testflight invite you were sent'), 'no beta link yet: plain words, no dead button');
});

test('the Smart App Banner is ready for the App Store: digits only, with the link as its argument', () => {
  const page = linkPage({ code: LIVE, from: null, appUrl: null, baseUrl: 'https://links.example', appStoreId: '1234567890' });
  assert.ok(page.includes(`<meta name="apple-itunes-app" content="app-id=1234567890, app-argument=https://links.example/i/${LIVE}">`));
  const bad = linkPage({ code: LIVE, from: null, appUrl: null, baseUrl: 'https://links.example', appStoreId: '12"><script>' });
  assert.equal(bad.includes('apple-itunes-app'), false, 'anything but digits: no banner');
});

test('everything put on the page is escaped', () => {
  const page = linkPage({ code: LIVE, from: '<img src=x onerror=alert(1)>', appUrl: 'https://x.test/"><script>alert(1)</script>', baseUrl: 'https://links.example' });
  assert.equal(page.includes('<img'), false, 'the name');
  assert.equal(page.includes('"><script>alert'), false, 'the beta link');
  assert.equal((page.match(/<script>/g) ?? []).length, 1, 'only the copy script');
});

test('the CSP pins the one script by its hash and allows nothing else to load', async () => {
  const h = await serve();
  try {
    const { res } = await h.get(`/i/${LIVE}`);
    const csp = res.headers.get('content-security-policy');
    assert.equal(csp, LINK_PAGE_CSP);
    const hash = createHash('sha256').update(COPY_SCRIPT).digest('base64');
    assert.ok(csp!.includes(`script-src 'sha256-${hash}'`));
    assert.ok(csp!.includes("default-src 'none'"));
  } finally {
    await h.close();
  }
});

test('a live page and a neutral page differ only in who sent it; no cookie, nothing logged', async () => {
  const h = await serve();
  try {
    const live = await h.get(`/i/${LIVE}`);
    const unknown = await h.get(`/i/${UNKNOWN}`);
    assert.ok(live.body.includes('ana saved you a place'));
    assert.equal(unknown.body.includes('ana'), false);
    assert.equal(blank(live.body, LIVE).replaceAll('ana saved you a place on retrospect', 'a place on retrospect'), blank(unknown.body, UNKNOWN));
    for (const r of [live.res, unknown.res]) {
      assert.equal(r.status, 200);
      assert.equal(r.headers.get('set-cookie'), null);
      assert.equal(r.headers.get('cache-control'), 'no-store');
    }
    assert.deepEqual(h.logged, [], 'the page never logs (a code, a link or anything else)');
    assert.deepEqual(h.bugs, []);
  } finally {
    await h.close();
  }
});

test('even timing: live, unknown and capped codes each cost exactly one lookup; capped is the neutral page', async () => {
  const h = await serve();
  try {
    await h.get(`/i/${LIVE}`);
    await h.get(`/i/${UNKNOWN}`);
    assert.equal(h.looked.length, 2);
  } finally {
    await h.close();
  }
  const capped = await serve({ attempts: new MemoryInviteAttempts({ windowMs: 86_400_000, total: 0, perAccount: 0, perAccountPastTotal: 0, perAddress: 0 }) });
  try {
    const page = await capped.get(`/i/${LIVE}`);
    assert.equal(capped.looked.length, 1, 'over the cap: still one lookup');
    assert.notEqual(capped.looked[0], hashCode(LIVE), 'of a random hash, never the code');
    assert.equal(page.body.includes('ana'), false, 'and the neutral page');
    assert.ok(page.body.includes(`retrospect://invite/${LIVE}`), 'which still carries the steps');
  } finally {
    await capped.close();
  }
});

test('an uppercase path and a lowercase, dashed code reach the same page', async () => {
  const h = await serve();
  try {
    const plain = await h.get(`/i/${LIVE}`);
    const upper = await h.get(`/I/${LIVE}`);
    const dashed = await h.get(`/i/${displayCode(LIVE).toLowerCase()}`);
    assert.equal(upper.body, plain.body);
    assert.equal(dashed.body, plain.body);
  } finally {
    await h.close();
  }
});

test('the app-link file opens /i/* in the app whatever the case of the path', async () => {
  const h = await serve();
  try {
    const { body } = await h.get('/.well-known/apple-app-site-association');
    assert.deepEqual(JSON.parse(body), {
      applinks: { details: [{ appIDs: ['ABCDE12345.com.shauryanarang.Retrospect'], components: [{ '/': '/i/*', caseSensitive: false, comment: 'invite links' }] }] },
    });
  } finally {
    await h.close();
  }
});
