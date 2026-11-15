/**
 * Shorter invite codes over HTTP on the real app (harness), with invites on a
 * real Postgres (PGlite, every migration, run as service_role): change 51,
 * F156/F161. The server reads 8 or 13 characters, keeps making 13 until the
 * setting says 8, survives a clash when making short ones, and counts wrong
 * codes (a total for everyone, a lockout per account, a cap per address).
 *
 * The bars C1, C2, C3 and C5 of tests/fixtures/gates/invite-code.json are
 * here; the sums (G1 to G5) are in invite-code-gate.test.ts.
 */
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import type { AddressInfo } from 'node:net';
import { join } from 'node:path';
import test, { after, before } from 'node:test';
import express from 'express';
import { asServiceRole, freshDatabase, insertUser, type PGlite } from './support/database.js';
import { pgliteRpc } from './support/pglite-rpc.js';
import { startHarness, type Harness } from './support/harness.js';
import { supabaseAccessStore, type AccessState, type AccessStore } from '../src/access/store.js';
import { supabaseInviteStore, type InviteStore } from '../src/invites/store.js';
import { type CodeLength, displayCode, hashCode, INVITES_EACH, memberInvitesPerPerson, MINT_ATTEMPTS, newCode, normaliseCode, openCode, sealCode } from '../src/invites/codes.js';
import { addressKey, MemoryInviteAttempts } from '../src/invites/attempts.js';
import { config } from '../src/utils/config.js';
import { DOOR_LIMITS } from '../src/doors/limits.js';

const KEY = process.env.INVITE_CODE_KEY ?? '';
const T0 = Date.parse('2026-11-14T09:00:00.000Z');
const MINUTE = 60_000;
const DAY = 24 * 60 * MINUTE;
const NOT_LIVE = { success: true, data: { live: false, face: null } };
let db: PGlite;
let access: AccessStore;
let invites: InviteStore;

function asService<T extends object>(store: T): T {
  return Object.fromEntries(Object.entries(store).map(([k, fn]) => [k, (...a: unknown[]) => asServiceRole(db, () => (fn as (...x: unknown[]) => Promise<unknown>)(...a))])) as T;
}

before(async () => {
  db = await freshDatabase();
  access = asService(supabaseAccessStore(pgliteRpc(db)));
  invites = asService(supabaseInviteStore(pgliteRpc(db)));
});
after(async () => { await db.close(); });

let seq = 9000;
/** Deterministic codes of either length: a counter, no randomness. */
const nextCode = (length: CodeLength = 8) => newCode((n) => { const b = Buffer.alloc(n); b.writeUInt32BE(++seq, n - 4); return b; }, length);

async function person(h: Harness, state: AccessState, firstName?: string): Promise<string> {
  const id = await insertUser(db);
  await db.query(`UPDATE users SET access = $2, first_name = $3 WHERE id = $1`, [id, state, firstName ?? null]);
  h.users.set(id, { id, appleUserId: `apple-${id}`, access: state, ...(firstName ? { firstName } : {}) });
  return id;
}

/** An invite row for this code (a fresh one unless given), as the server stores it: the hash, and the code sealed. */
async function invite(opts: { code?: string; length?: CodeLength; owner?: string; expiresAt?: string; revoked?: boolean; usedBy?: string } = {}): Promise<string> {
  const code = opts.code ?? nextCode(opts.length ?? 8);
  await db.query(
    `INSERT INTO invites (code_hash, code_ciphertext, kind, owner_user_id, expires_at, revoked_at, used_by_user_id, used_at) VALUES ($1, $2, $3, $4, $5, $6, $7, $8)`,
    [hashCode(code), sealCode(code, KEY), opts.owner ? 'member' : 'founder', opts.owner ?? null, opts.expiresAt ?? null,
      opts.revoked ? new Date(T0).toISOString() : null, opts.usedBy ?? null, opts.usedBy ? new Date(T0).toISOString() : null],
  );
  return code;
}

type Limits = ConstructorParameters<typeof MemoryInviteAttempts>[0];
const SMALL = { windowMs: DAY, total: 6, perAccount: 4, perAccountPastTotal: 2, perAddress: 1000 };
/** The app with a counting store, so "no lookup" can be proven; `limits` swaps in a small counter. */
async function harness(opts: { limits?: Limits; mint?: CodeLength; store?: InviteStore; memberInvites?: number } = {}) {
  const lookups = { face: 0, check: 0, redeem: 0, faceHashes: [] as string[] };
  const base = opts.store ?? invites;
  const counting: InviteStore = {
    ...base,
    face: (...a) => { lookups.face++; lookups.faceHashes.push(String(a[0])); return base.face(...a); },
    check: (...a) => { lookups.check++; return base.check(...a); },
    redeem: (...a) => { lookups.redeem++; return base.redeem(...a); },
  };
  const h = await startHarness({
    access, invites: counting, now: T0,
    ...(opts.limits ? { inviteAttempts: new MemoryInviteAttempts(opts.limits) } : {}),
    ...(opts.mint ? { inviteCodeLength: opts.mint } : {}),
    ...(opts.memberInvites !== undefined ? { memberInvitesPerPerson: opts.memberInvites } : {}),
  });
  return { h, lookups };
}

const as = (h: Harness, id: string) => ({ Authorization: `Bearer ${h.asUser(id)}` });
const check = (h: Harness, id: string, code: string) => h.request('POST', '/v2/invites/check', { code }, as(h, id));
const redeem = (h: Harness, id: string, code: string) => h.request('POST', '/v2/invites/redeem', { code }, as(h, id));
const preview = async (h: Harness, code: string) => (await fetch(`${h.url}/public/invites/${encodeURIComponent(code)}`)).json() as Promise<{ data: { live: boolean } }>;
const page = async (h: Harness, code: string) => {
  const res = await fetch(`${h.url}/i/${encodeURIComponent(code)}`);
  assert.equal(res.status, 200, 'the link page is never an error');
  return res.text();
};
const errorCode = (body: unknown) => (body as { error?: { code?: string } }).error?.code;
const retryAfter = (body: unknown) => (body as { error: { retryAfterSeconds?: number } }).error.retryAfterSeconds ?? 0;
const data = <T>(body: unknown) => (body as { data: T }).data;
const sealedOf = async (owner: string) =>
  (await db.query<{ code_ciphertext: string }>(`SELECT code_ciphertext FROM invites WHERE owner_user_id = $1 AND kind = 'member' ORDER BY serial`, [owner])).rows.map((r) => openCode(r.code_ciphertext, KEY));
const spent = async (code: string) =>
  (await db.query<{ used: boolean }>(`SELECT used_by_user_id IS NOT NULL used FROM invites WHERE code_hash = $1`, [hashCode(code)])).rows[0]!.used;

/** One code with a 0 and a 1 in it at each length, and the ways a person might type it. */
const TYPED: Record<CodeLength, { code: string; ways: string[] }> = {
  8: { code: '10AB01CD', ways: ['10AB01CD', '10ab01cd', '10AB-01CD', '10ab 01cd', ' 10AB - 01CD ', 'loab-oicd', 'IOAB OLCD', 'l0Ab-o1cD'] },
  13: { code: '10AB01CD10EF7', ways: ['10AB01CD10EF7', '10ab01cd10ef7', '10AB-01CD-10EF-7', '10ab 01cd 10ef 7', 'loab-oicd-ioef-7', 'IOAB OLCD LOEF 7', '10ab-01CD 10ef-7'] },
};

test('a code is 8 or 13 characters once tidied: every other length is not a code', () => {
  for (const length of [8, 13] as const) {
    const { code, ways } = TYPED[length];
    for (const way of ways) assert.equal(normaliseCode(way), code, `"${way}"`);
    assert.equal(normaliseCode(nextCode(length))?.length, length);
  }
  const full = 'ABCDEFGH0123456789';
  for (const n of [0, 1, 4, 6, 7, 9, 10, 11, 12, 14, 16, 18]) assert.equal(normaliseCode(full.slice(0, n)), null, `${n} characters`);
  assert.equal(normaliseCode('ABCD-EFGH-'), 'ABCDEFGH', 'dashes never count as characters');
  assert.equal(normaliseCode('ABCDEFGU'), null, 'U is not in the alphabet, at 8 as at 13');
  assert.equal(normaliseCode('ABCDEFG!'), null);
  assert.equal(normaliseCode('A'.repeat(65)), null);
  assert.equal(displayCode('10AB01CD'), '10AB-01CD', 'a short code is shown 4-4');
  assert.equal(displayCode('10AB01CD10EF7'), '10AB-01CD-10EF-7', 'a long one as before');
});

for (const length of [8, 13] as const) {
  test(`C1: a ${length}-character code previews, opens its page, checks and redeems however it is typed`, async () => {
    const { h } = await harness();
    try {
      const { code, ways } = TYPED[length];
      const priya = await person(h, 'member', 'priya');
      await db.query(`DELETE FROM invites WHERE code_hash = $1`, [hashCode(code)]);
      await invite({ code, owner: priya });
      const sam = await person(h, 'waitlisted', 'sam');
      for (const way of ways) {
        assert.equal((await preview(h, way)).data.live, true, `preview "${way}"`);
        assert.ok((await page(h, way)).includes('priya saved you a place'), `page "${way}"`);
        const checked = await check(h, sam, way);
        assert.equal(checked.status, 200, `check "${way}"`);
        assert.equal(data<{ usable: boolean }>(checked.body).usable, true, `check "${way}"`);
        h.clock.now += 3 * MINUTE;
      }
      assert.ok((await page(h, code)).includes(displayCode(code)), 'the page shows it in fours');
      const torn = await redeem(h, sam, ways[ways.length - 1]!);
      assert.equal(torn.status, 200);
      assert.equal(data<{ invitedBy: string }>(torn.body).invitedBy, 'priya');
      assert.equal(await spent(code), true);
      // Every other way of typing it is the same code: sam's own retry is the same 200, anyone else's is "used".
      h.clock.now += 11 * MINUTE;
      assert.equal((await redeem(h, sam, ways[1]!)).status, 200);
      assert.equal(errorCode((await redeem(h, await person(h, 'waitlisted'), ways[2]!)).body), 'invite_used');
      assert.equal((await preview(h, code)).data.live, false, 'and it is no longer live');
    } finally {
      await h.close();
    }
  });
}

test('C2: other lengths are refused with no lookup when signed in, and are "not live" on the public doors', async () => {
  const { h, lookups } = await harness();
  try {
    const sam = await person(h, 'waitlisted');
    const full = 'ABCDEFGH0123456789';
    const wrongLengths = [1, 4, 7, 9, 10, 12, 14].map((n) => full.slice(0, n));
    for (const typed of wrongLengths) {
      const checked = await check(h, sam, typed);
      assert.equal(checked.status, 400, `check ${typed.length}`);
      assert.equal(errorCode(checked.body), 'invite_invalid');
      assert.deepEqual(await preview(h, typed), NOT_LIVE, `preview ${typed.length}`);
      assert.equal((await page(h, typed)).includes('saved you a place'), false, `page ${typed.length}`);
    }
    for (const typed of wrongLengths.slice(0, 4)) assert.equal(errorCode((await redeem(h, sam, typed)).body), 'invite_invalid', `redeem ${typed.length}`);
    assert.equal(lookups.check, 0, 'check never reached the database');
    assert.equal(lookups.redeem, 0, 'nor did redeem');
    // And none of it counted as a wrong guess: sam still has every try.
    h.clock.now += 11 * MINUTE;
    const eight = await invite();
    assert.equal((await check(h, sam, eight)).status, 200);
  } finally {
    await h.close();
  }
});

test('new codes are 13 characters by default, and 8 only when the server is set to 8', async () => {
  for (const [mint, length] of [[undefined, 13], [13, 13], [8, 8]] as const) {
    const { h } = await harness(mint ? { mint } : {});
    try {
      const sam = await person(h, 'waitlisted');
      assert.equal((await redeem(h, sam, await invite())).status, 200);
      const made = await sealedOf(sam);
      assert.equal(made.length, 3);
      for (const c of made) {
        assert.equal(c.length, length, `set to ${mint ?? 'nothing'}`);
        assert.equal(normaliseCode(c), c);
      }
      h.users.set(sam, { ...h.users.get(sam)!, access: 'approved' });
      const mine = await h.request('GET', '/v2/invites/mine', undefined, as(h, sam));
      const links = data<{ invites: { link: string }[] }>(mine.body).invites.map((i) => i.link);
      assert.deepEqual(links.map((l) => l.split('/i/')[1]).sort(), [...made].sort(), 'and the links carry them');
      // A friend gets in with one of them.
      assert.equal((await redeem(h, await person(h, 'waitlisted'), made[0]!)).status, 200);
    } finally {
      await h.close();
    }
  }
});

test('a clash when making short codes is tried again: the redeem succeeds, three codes, the invite spent once', async () => {
  // The first try's first new hash is swapped for one already in the table, so Postgres itself raises the UNIQUE clash.
  const taken = await invite();
  let tries = 0;
  const clashingOnce: InviteStore = { ...invites, redeem: (input) => invites.redeem(++tries === 1 ? { ...input, newHashes: [hashCode(taken), ...input.newHashes.slice(1)] } : input) };
  const { h, lookups } = await harness({ mint: 8, store: clashingOnce });
  try {
    const sam = await person(h, 'waitlisted');
    const code = await invite();
    const torn = await redeem(h, sam, code);
    assert.equal(torn.status, 200);
    assert.equal(lookups.redeem, 2, 'the first try clashed, the second went through');
    assert.equal(await spent(code), true);
    const made = await sealedOf(sam);
    assert.equal(made.length, 3, 'exactly three, none from the failed try');
    assert.equal(made.every((c) => c.length === 8), true);
    assert.equal(await spent(taken), false, 'the code that was clashed with is untouched');
    assert.equal(JSON.stringify(h.logLines).includes('23505'), false);
  } finally {
    await h.close();
  }
});

test('a clash every time gives up after a few tries: an error, nothing spent, nobody let in', async () => {
  const taken = await invite();
  const always: InviteStore = { ...invites, redeem: (input) => invites.redeem({ ...input, newHashes: [hashCode(taken), ...input.newHashes.slice(1)] }) };
  // One wrong code locks an account here, so "our failure cost sam a try" would show at once.
  const { h, lookups } = await harness({ mint: 8, store: always, limits: { ...SMALL, perAccount: 1 } });
  try {
    const sam = await person(h, 'waitlisted');
    const code = await invite();
    const res = await redeem(h, sam, code);
    assert.equal(res.status, 500);
    assert.equal(errorCode(res.body), 'internal');
    assert.equal(lookups.redeem, MINT_ATTEMPTS);
    assert.equal(await spent(code), false, 'the transaction rolled back each time');
    assert.equal((await sealedOf(sam)).length, 0);
    assert.equal((await db.query<{ access: string }>(`SELECT access FROM users WHERE id = $1`, [sam])).rows[0]!.access, 'waitlisted');
    // Our fault, not a wrong guess: it didn't cost sam a try.
    h.clock.now += 11 * MINUTE;
    assert.equal((await check(h, sam, code)).status, 200);
  } finally {
    await h.close();
  }
});

test('the founder\'s tools make codes at the set length and retry a clash too', async () => {
  const { mountAdmin } = await import('../src/routes/admin-mount.js');
  const taken = await invite();
  let creates = 0;
  const clashingOnce: InviteStore = { ...invites, create: (input) => invites.create(++creates === 1 ? { ...input, hashes: [hashCode(taken), ...input.hashes.slice(1)] } : input) };
  const serve = async (codeLength?: CodeLength) => {
    const app = express();
    app.use(express.json());
    mountAdmin(app, {
      secret: 'test-admin-secret', publicDir: join(__dirname, '..', 'src', 'public'),
      invites: { invites: clashingOnce, now: () => T0, codeKey: KEY, baseUrl: 'https://retrospect-api.onrender.com', ...(codeLength ? { codeLength } : {}) },
    });
    const server = createServer(app);
    await new Promise<void>((r) => server.listen(0, '127.0.0.1', r));
    const post = async (path: string, body: unknown) => {
      const res = await fetch(`http://127.0.0.1:${(server.address() as AddressInfo).port}/admin${path}`, {
        method: 'POST', headers: { 'x-admin-secret': 'test-admin-secret', 'Content-Type': 'application/json' }, body: JSON.stringify(body),
      });
      return { status: res.status, body: await res.json() as { data: { invites: { code: string; link: string }[] } } };
    };
    return { post, close: () => server.close() };
  };
  const short = await serve(8);
  const long = await serve();
  try {
    const made = await short.post('/invites', { count: 3, kind: 'founder' });
    assert.equal(made.status, 200);
    assert.equal(creates, 2, 'one clash, one retry');
    for (const { code, link } of made.body.data.invites) {
      assert.match(code, /^[0-9A-HJKMNP-TV-Z]{4}-[0-9A-HJKMNP-TV-Z]{4}$/, 'shown 4-4');
      assert.match(link, /\/i\/[0-9A-HJKMNP-TV-Z]{8}$/);
      assert.equal((await db.query(`SELECT 1 FROM invites WHERE code_hash = $1`, [hashCode(normaliseCode(code)!)])).rows.length, 1, 'the codes shown are the ones stored');
    }
    const still = await long.post('/invites', { count: 1, kind: 'review' });
    assert.match(still.body.data.invites[0]!.link, /\/i\/[0-9A-HJKMNP-TV-Z]{13}$/, 'with no setting: 13, as before');
  } finally {
    short.close();
    long.close();
  }
});

test('lockout with the shipped numbers: the 31st wrong code of a day is refused, a right one too, and a day later it works', async () => {
  const { h, lookups } = await harness();
  try {
    const { perAccount, windowMs } = DOOR_LIMITS.inviteWrongCodes;
    const sam = await person(h, 'waitlisted');
    const right = await invite();
    for (let i = 0; i < perAccount; i++) {
      if (i > 0 && i % 15 === 0) h.clock.now += 11 * MINUTE; // stay under the 10-minute limit, which is not what this proves
      // A right code in between costs nothing.
      if (i === 7) assert.equal((await check(h, sam, right)).status, 200);
      assert.equal(errorCode((await check(h, sam, nextCode(i % 2 ? 8 : 13))).body), 'invite_invalid', `wrong code ${i + 1}`);
    }
    h.clock.now += 11 * MINUTE;
    const before = lookups.check;
    const locked = await check(h, sam, nextCode());
    assert.equal(locked.status, 429);
    assert.equal(errorCode(locked.body), 'rate_limited');
    assert.ok(retryAfter(locked.body) > 23 * 3600 && retryAfter(locked.body) <= 24 * 3600, `waits most of a day (${retryAfter(locked.body)}s)`);
    assert.equal(errorCode((await check(h, sam, right)).body), 'rate_limited', 'a right code is refused too, or the lock would not stop a guesser');
    assert.equal(errorCode((await redeem(h, sam, right)).body), 'rate_limited', 'on the tear as well');
    assert.equal(lookups.check, before, 'and nothing was looked up');
    assert.equal(await spent(right), false);
    const priya = await person(h, 'waitlisted');
    assert.equal((await check(h, priya, right)).status, 200, 'someone else on the same address is not locked');
    h.clock.now = T0 + windowMs + 1;
    assert.equal((await check(h, sam, right)).status, 200, 'a day after the first wrong code, sam can try again');
    assert.equal((await redeem(h, sam, right)).status, 200);
  } finally {
    await h.close();
  }
});

test('used and expired codes count as wrong guesses; your own code and "already in" do not', async () => {
  const { h } = await harness({ limits: { ...SMALL, perAccount: 3 } });
  try {
    const owner = await person(h, 'member', 'priya');
    const used = await invite({ owner, usedBy: await person(h, 'member') });
    const expired = await invite({ owner, expiresAt: new Date(T0 - 1000).toISOString() });
    const revoked = await invite({ owner, revoked: true });
    const live = await invite({ owner });
    const sam = await person(h, 'waitlisted');
    const member = await person(h, 'member');
    for (let i = 0; i < 6; i++) assert.equal((await check(h, member, live)).status, 200, 'already in: never a wrong guess');
    assert.equal(errorCode((await check(h, sam, used)).body), 'invite_used');
    assert.equal(errorCode((await check(h, sam, expired)).body), 'invite_expired');
    assert.equal(errorCode((await check(h, sam, revoked)).body), 'invite_invalid');
    assert.equal(errorCode((await check(h, sam, live)).body), 'rate_limited', 'three that were not live: locked');
    const ana = await person(h, 'waitlisted');
    assert.equal((await redeem(h, ana, live)).status, 200);
    h.users.set(ana, { ...h.users.get(ana)!, access: 'approved' });
    for (let i = 0; i < 4; i++) assert.equal((await redeem(h, ana, live)).status, 200, 'your own code again: never a wrong guess');
  } finally {
    await h.close();
  }
});

test('at the total cap: the public doors say "not live" without looking the code up, a right code still gets a signed-in person in, and a wrong one gets a few tries', async () => {
  const { h, lookups } = await harness({ limits: SMALL });
  try {
    const priya = await person(h, 'member', 'priya');
    const live = await invite({ owner: priya });
    assert.equal((await preview(h, live)).data.live, true, 'before the cap: live');
    for (let i = 0; i < SMALL.total; i++) assert.deepEqual(await preview(h, nextCode()), NOT_LIVE);
    const looked = lookups.face;

    // The public doors: generic, and no lookup.
    assert.deepEqual(await preview(h, live), NOT_LIVE, 'a live code previews as not live');
    const neutral = await page(h, live);
    assert.equal(neutral.includes('priya'), false, 'the link page is the neutral page');
    assert.ok(neutral.includes(displayCode(live)), 'still showing the code from the link, to type in');
    // Review finding 7 (f215): each over-cap answer does exactly one lookup, of a random hash, so it takes a
    // lookup's time; the live code itself is never looked up.
    assert.equal(lookups.face, looked + 2, 'exactly one even-timing lookup per over-cap answer');
    assert.ok(!lookups.faceHashes.slice(looked).includes(hashCode(live)), 'never the live code');

    // A real person with a right code: sign in, check, tear. All as normal.
    const sam = await person(h, 'waitlisted', 'sam');
    const checked = await check(h, sam, live);
    assert.equal(checked.status, 200);
    assert.equal(data<{ face: { from: string } }>(checked.body).face.from, 'priya');
    assert.equal((await redeem(h, sam, live)).status, 200);

    // A signed-in guesser: two more wrong codes, then locked, though far from the per-account 4.
    const guesser = await person(h, 'waitlisted');
    for (let i = 0; i < SMALL.perAccountPastTotal; i++) assert.equal(errorCode((await check(h, guesser, nextCode())).body), 'invite_invalid');
    const refused = await check(h, guesser, nextCode());
    assert.equal(refused.status, 429);
    assert.ok(retryAfter(refused.body) > 0);

    // The cap frees as the day rolls.
    h.clock.now = T0 + DAY + 1;
    const other = await invite({ owner: priya });
    assert.equal((await preview(h, other)).data.live, true, 'a day later the preview answers again');
    assert.ok((await page(h, other)).includes('priya saved you a place'));
    assert.equal(errorCode((await check(h, guesser, nextCode())).body), 'invite_invalid', 'and the guesser has tries again');
  } finally {
    await h.close();
  }
});

test('an address over its own cap gets "not live" on the public doors without looking the code up, while a signed-in person there is untouched', async () => {
  const { h, lookups } = await harness({ limits: { ...SMALL, total: 1000, perAddress: 3 } });
  try {
    const priya = await person(h, 'member', 'priya');
    const live = await invite({ owner: priya });
    // Right codes never count, however many, on either public door.
    for (let i = 0; i < 6; i++) {
      assert.equal((await preview(h, live)).data.live, true);
      assert.ok((await page(h, live)).includes('priya saved you a place'));
    }
    assert.deepEqual(await preview(h, nextCode()), NOT_LIVE);
    assert.equal((await page(h, nextCode())).includes('priya'), false);
    assert.deepEqual(await preview(h, nextCode(13)), NOT_LIVE);
    const looked = lookups.face;
    assert.deepEqual(await preview(h, live), NOT_LIVE, 'the address is over: a live code previews as not live');
    assert.equal((await page(h, live)).includes('priya'), false);
    assert.equal(lookups.face, looked + 2, 'exactly one even-timing lookup per over-cap answer (f215)');
    assert.ok(!lookups.faceHashes.slice(looked).includes(hashCode(live)), 'never the live code');
    assert.equal((await check(h, await person(h, 'waitlisted'), live)).status, 200, 'signed in, the code still checks');
    h.clock.now += DAY + 1;
    assert.equal((await preview(h, live)).data.live, true);
  } finally {
    await h.close();
  }
});

test('a lookup that fails is our fault, not a wrong guess: it costs the address nothing', async () => {
  let failing = true;
  const flaky: InviteStore = { ...invites, face: (...a) => (failing ? Promise.reject(new Error('invite_face failed (57014)')) : invites.face(...a)) };
  // One wrong code closes the address here, so a failure counted as a guess would show at once.
  const { h } = await harness({ limits: { ...SMALL, total: 1000, perAddress: 1 }, store: flaky });
  const real = console.error;
  console.error = () => undefined;
  try {
    const live = await invite({ owner: await person(h, 'member', 'priya') });
    for (let i = 0; i < 3; i++) {
      assert.equal((await fetch(`${h.url}/public/invites/${live}`)).status, 500, 'the preview says it failed');
      assert.equal((await page(h, live)).includes('priya'), false, 'the page falls back to the neutral page');
    }
    failing = false;
    assert.equal((await preview(h, live)).data.live, true, 'and the address can still look');
    assert.ok((await page(h, live)).includes('priya saved you a place'));
  } finally {
    console.error = real;
    await h.close();
  }
});

test('C3: the preview gives the identical body for unknown, used, revoked, expired, malformed and over the cap', async () => {
  const { h } = await harness({ limits: { ...SMALL, total: 9 } });
  try {
    const owner = await person(h, 'member', 'priya');
    const live = await invite({ owner });
    const cases: [string, string][] = [
      ['unknown short', nextCode(8)], ['unknown long', nextCode(13)],
      ['used', await invite({ owner, usedBy: await person(h, 'member') })],
      ['revoked', await invite({ owner, revoked: true })],
      ['expired', await invite({ owner, expiresAt: new Date(T0 - 1000).toISOString() })],
      ['malformed', 'not a code'], ['ten characters', 'ABCDEFGH01'], ['outside the alphabet', 'UUUUUUUU'],
    ];
    const bodies = new Set<string>();
    const pages = new Set<string>();
    for (const [label, c] of cases) {
      const res = await fetch(`${h.url}/public/invites/${encodeURIComponent(c)}`);
      assert.equal(res.status, 200, label);
      bodies.add(await res.text());
      pages.add(normaliseCode(c) ? (await page(h, c)).replaceAll(displayCode(normaliseCode(c)!), 'CODE').replaceAll(normaliseCode(c)!, 'CODE') : await page(h, c));
    }
    // Five well-formed wrong codes on each door: 10, over the total of 9. A live code now.
    const over = await fetch(`${h.url}/public/invites/${live}`);
    assert.equal(over.status, 200, 'over the cap is not an error');
    bodies.add(await over.text());
    pages.add((await page(h, live)).replaceAll(displayCode(live), 'CODE').replaceAll(live, 'CODE'));
    assert.deepEqual([...bodies], [JSON.stringify(NOT_LIVE)], 'one body for all of them');
    assert.equal(pages.size, 2, 'the link page: one neutral page with the code to type, one without (not a code)');
    assert.equal([...pages].some((p) => p.includes('priya')), false);
  } finally {
    await h.close();
  }
});

test('C5: rows that were in invites before are the same afterwards: nothing deleted, nothing altered', async () => {
  const owner = await insertUser(db);
  const old = [await invite({ length: 13, owner }), await invite({ length: 13, owner }), await invite({ length: 13, owner, revoked: true }), await invite({ length: 13 })];
  const snapshot = async () => JSON.stringify((await db.query(`SELECT * FROM invites WHERE code_hash = ANY($1) ORDER BY id`, [old.map(hashCode)])).rows);
  const countAll = async () => (await db.query<{ n: number }>(`SELECT count(*)::int n FROM invites`)).rows[0]!.n;
  const before = await snapshot();
  const rowsBefore = await countAll();
  const always: InviteStore = { ...invites, redeem: (input) => invites.redeem({ ...input, newHashes: [hashCode(old[0]!), ...input.newHashes.slice(1)] }) };
  for (const store of [invites, always]) {
    const { h } = await harness({ limits: SMALL, mint: 8, store });
    try {
      const sam = await person(h, 'waitlisted');
      // Looked at every way, by old and new lengths, right and wrong, under and over the cap; a clash against an old row.
      for (const c of old) { await preview(h, c); await page(h, c.toLowerCase()); await check(h, sam, displayCode(c)); }
      for (let i = 0; i < 8; i++) { await preview(h, nextCode(i % 2 ? 8 : 13)); await check(h, sam, nextCode()); }
      await redeem(h, await person(h, 'waitlisted'), await invite());
    } finally {
      await h.close();
    }
  }
  assert.equal(await snapshot(), before, 'altered: 0');
  assert.ok(await countAll() >= rowsBefore, 'deleted: 0');
  // And an old code still does its job afterwards.
  const { h } = await harness();
  try {
    assert.equal((await redeem(h, await person(h, 'waitlisted'), old[3]!.toLowerCase())).status, 200);
  } finally {
    await h.close();
  }
});

test('no code and no hash reaches a log: not from a wrong guess, a lockout, the cap, or a failed mint', async () => {
  const taken = await invite();
  const always: InviteStore = { ...invites, redeem: (input) => invites.redeem({ ...input, newHashes: [hashCode(taken), ...input.newHashes.slice(1)] }) };
  const { h } = await harness({ limits: SMALL, mint: 8, store: always });
  const printed: string[] = [];
  const real = { log: console.log, warn: console.warn, error: console.error, info: console.info };
  for (const k of Object.keys(real) as (keyof typeof real)[]) console[k] = (...a: unknown[]) => { printed.push(a.map(String).join(' ')); };
  const secrets: string[] = [];
  const note = (c: string) => { secrets.push(c, c.toLowerCase(), displayCode(c), displayCode(c).toLowerCase(), hashCode(c)); return c; };
  try {
    const priya = await person(h, 'member', 'priya');
    const live = note(await invite({ owner: priya }));
    const long = note(await invite({ owner: priya, length: 13 }));
    note(taken);
    const sam = await person(h, 'waitlisted');
    await preview(h, displayCode(live));
    await page(h, long.toLowerCase());
    await check(h, sam, live);
    await redeem(h, sam, live); // the mint clashes every time: a 500, reported as a bug
    for (let i = 0; i < 6; i++) { await check(h, sam, note(nextCode())); await preview(h, note(nextCode(13))); await page(h, note(nextCode())); }
    await preview(h, live);
    await check(h, sam, long);
    const all = [...h.logLines, ...printed].join('\n');
    assert.ok(h.logLines.some((l) => l.includes('invites.check')), 'the doors were logged');
    assert.ok(h.logLines.some((l) => l.includes('rate_limited')), 'including a refusal');
    for (const s of secrets) assert.equal(all.includes(s), false, 'a code, a code as typed, or a hash is in a log');
    assert.equal(/[0-9a-f]{64}/.test(all), false, 'nothing that looks like a hash at all');
  } finally {
    Object.assign(console, real);
    await h.close();
  }
});

test('F262: by default (MEMBER_INVITES_PER_PERSON unset), being let in gives the person three codes to pass on', async () => {
  assert.equal(config.invites.perPerson, INVITES_EACH, 'the shipped default is the one constant');
  assert.equal(INVITES_EACH, 3);
  const { h } = await harness();
  try {
    const code = await invite();
    const sam = await person(h, 'waitlisted', 'sam');
    assert.equal((await redeem(h, sam, code)).status, 200, 'let in');
    const owned = await db.query<{ n: number }>(`SELECT count(*)::int n FROM invites WHERE owner_user_id = $1`, [sam]);
    assert.equal(owned.rows[0]!.n, 3, 'three codes minted for them');
    const mine = await h.request('GET', '/v2/invites/mine', undefined, as(h, sam));
    assert.equal(data<{ invites: unknown[] }>(mine.body).invites.length, 3, 'and "your invites" lists three');
  } finally {
    await h.close();
  }
});

test('the switch: with MEMBER_INVITES_PER_PERSON at 0, being let in gives the person no codes to pass on', async () => {
  const { h } = await harness({ memberInvites: 0 });
  try {
    const code = await invite();
    const sam = await person(h, 'waitlisted', 'sam');
    assert.equal((await redeem(h, sam, code)).status, 200, 'still let in');
    const owned = await db.query<{ n: number }>(`SELECT count(*)::int n FROM invites WHERE owner_user_id = $1`, [sam]);
    assert.equal(owned.rows[0]!.n, 0, 'no codes minted for them');
    const mine = await h.request('GET', '/v2/invites/mine', undefined, as(h, sam));
    assert.deepEqual(data<{ invites: unknown[] }>(mine.body).invites, [], 'and "your invites" is empty');
  } finally {
    await h.close();
  }
});

test('the setting: unset or empty is 3 (F262); a whole number from 0 to 10 as is; anything else 0, never more than meant', () => {
  assert.equal(memberInvitesPerPerson(undefined), 3);
  assert.equal(memberInvitesPerPerson(''), 3);
  assert.equal(memberInvitesPerPerson('  '), 3);
  assert.equal(memberInvitesPerPerson('3'), 3);
  assert.equal(memberInvitesPerPerson(' 0 '), 0);
  assert.equal(memberInvitesPerPerson('-1'), 0);
  assert.equal(memberInvitesPerPerson('2.5'), 0);
  assert.equal(memberInvitesPerPerson('99'), 0);
  assert.equal(memberInvitesPerPerson('three'), 0);
});

test('M2: the signed-in per-address limits count one /56 (and one IPv4, mapped or not) as one caller', async () => {
  const { h } = await harness();
  h.app.set('trust proxy', true);
  try {
    const sam = await person(h, 'waitlisted', 'sam');
    const from = (ip: string) => ({ ...as(h, sam), 'X-Forwarded-For': ip });
    // fill the redeem bucket from one address in 2001:db8:1:200::/56
    const max = DOOR_LIMITS.buckets.redeemAddress[0]!.max;
    for (let i = 0; i < max; i++) assert.equal(h.limiter.take(addressKey('2001:db8:1:201::1'), 'redeemAddress', h.clock.now).ok, true);
    const sibling = await h.request('POST', '/v2/invites/redeem', { code: nextCode() }, from('2001:db8:1:2ff::9'));
    assert.equal(sibling.status, 429, 'another /64 in the same /56 shares the bucket');
    assert.equal(errorCode(sibling.body), 'rate_limited');
    const elsewhere = await h.request('POST', '/v2/invites/redeem', { code: nextCode() }, from('2001:db8:1:300::9'));
    assert.notEqual(elsewhere.status, 429, 'the next /56 is its own caller');
    // the check bucket: a mapped IPv4 counts as its IPv4
    const checkMax = DOOR_LIMITS.buckets.inviteCheckAddress[0]!.max;
    for (let i = 0; i < checkMax; i++) assert.equal(h.limiter.take(addressKey('203.0.113.7'), 'inviteCheckAddress', h.clock.now).ok, true);
    const mapped = await h.request('POST', '/v2/invites/check', { code: nextCode() }, from('::ffff:203.0.113.7'));
    assert.equal(mapped.status, 429, '::ffff:203.0.113.7 is 203.0.113.7');
  } finally {
    await h.close();
  }
});
