/**
 * The wrong-code counter on its own (change 51, F161): a total for everyone,
 * a lockout per account, a cap per address, all over a rolling day. No clock,
 * no database: every call takes `now`.
 */
import assert from 'node:assert/strict';
import test from 'node:test';
import { DOOR_LIMITS } from '../src/doors/limits.js';
import { addressKey, MemoryInviteAttempts, worstCaseWrongCodesPerDay } from '../src/invites/attempts.js';

const T0 = 1_800_000_000_000;
const MINUTE = 60_000;
const HOUR = 60 * MINUTE;
const DAY = 24 * HOUR;
const SMALL = { windowMs: DAY, total: 6, perAccount: 4, perAccountPastTotal: 2, perAddress: 3 };

/** `n` wrong codes from one account; how many were let through. */
function wrongFrom(attempts: MemoryInviteAttempts, userId: string, n: number, now: number): number {
  let through = 0;
  for (let i = 0; i < n; i++) if (attempts.account(userId, now).ok) through++;
  return through;
}

test('the shipped numbers: 5,000 in total, 30 per account, 5 more per account past the total, 300 per address, over a day', () => {
  assert.deepEqual(DOOR_LIMITS.inviteWrongCodes, { windowMs: DAY, total: 5000, perAccount: 30, perAccountPastTotal: 5, perAddress: 300 });
  assert.equal(worstCaseWrongCodesPerDay(DOOR_LIMITS.inviteWrongCodes, { addresses: 1000, accounts: 1000 }), 10_000);
  assert.equal(worstCaseWrongCodesPerDay(DOOR_LIMITS.inviteWrongCodes, { addresses: 1, accounts: 1 }), 330);
  assert.equal(worstCaseWrongCodesPerDay(DOOR_LIMITS.inviteWrongCodes, { addresses: 100_000, accounts: 100_000 }), 505_000, 'the research\'s extreme column');
});

test('an account is locked after its wrong codes, for a right code too, and says how long to wait', () => {
  const attempts = new MemoryInviteAttempts(SMALL);
  assert.equal(wrongFrom(attempts, 'sam', 10, T0), SMALL.perAccount);
  assert.deepEqual(attempts.account('sam', T0 + HOUR), { ok: false, retryAfterSeconds: 23 * 3600 }, 'locked until the oldest wrong code is a day old');
  assert.equal(attempts.account('priya', T0 + HOUR).ok, true, 'another account is untouched');
});

test('a right code never counts: it gives its place back, once', () => {
  const attempts = new MemoryInviteAttempts(SMALL);
  for (let i = 0; i < 50; i++) {
    const admit = attempts.account('sam', T0 + i);
    assert.equal(admit.ok, true, `right code ${i + 1}`);
    if (admit.ok) { admit.right(); admit.right(); }
  }
  assert.equal(wrongFrom(attempts, 'sam', 10, T0 + 100), SMALL.perAccount, 'the full allowance is still there');
  for (let i = 0; i < 50; i++) {
    const admit = attempts.address('ip:1.2.3.4', T0 + i);
    assert.equal(admit.ok, true);
    if (admit.ok) admit.right();
  }
  assert.equal(attempts.tracked(), 1, 'nothing kept for the address: only sam\'s wrong codes');
});

test('lookups still in flight count as wrong until they come back right: many at once can\'t slip past the lockout', () => {
  const attempts = new MemoryInviteAttempts(SMALL);
  const inFlight = Array.from({ length: 10 }, () => attempts.account('sam', T0));
  assert.equal(inFlight.filter((a) => a.ok).length, SMALL.perAccount);
  for (const a of inFlight) if (a.ok) a.right();
  assert.equal(attempts.account('sam', T0).ok, true, 'and they free up when they turn out right');
});

test('an address is capped on its own count', () => {
  const attempts = new MemoryInviteAttempts(SMALL);
  for (let i = 0; i < SMALL.perAddress; i++) assert.equal(attempts.address('ip:1.2.3.4', T0).ok, true);
  assert.equal(attempts.address('ip:1.2.3.4', T0).ok, false);
  assert.equal(attempts.address('ip:5.6.7.8', T0).ok, true, 'another address is untouched');
  assert.equal(attempts.account('sam', T0).ok, true, 'and so is a signed-in person there: the address cap is for the public doors');
  assert.equal(attempts.address('ip:1.2.3.4', T0 + DAY).ok, true, 'a day later it is free');
});

test('past the total, every address is refused and an account gets a few more tries, no more', () => {
  const attempts = new MemoryInviteAttempts(SMALL);
  // 3 from one address, 3 from accounts: 6, the total.
  for (let i = 0; i < 3; i++) assert.equal(attempts.address('ip:1.1.1.1', T0).ok, true);
  assert.equal(wrongFrom(attempts, 'early', 3, T0), 3);
  assert.equal(attempts.address('ip:9.9.9.9', T0 + 1).ok, false, 'a fresh address: refused, the total is spent');
  assert.equal(wrongFrom(attempts, 'late', 10, T0 + 1), SMALL.perAccountPastTotal, 'a fresh account: two more');
  assert.equal(wrongFrom(attempts, 'early', 10, T0 + 1), 1, 'an account with three already: one more, its own lockout (4) comes first');
  // A right code past the total still goes through and costs nothing.
  for (let i = 0; i < 20; i++) {
    const admit = attempts.account('friend', T0 + 2);
    assert.equal(admit.ok, true);
    if (admit.ok) admit.right();
  }
  assert.equal(wrongFrom(attempts, 'friend', 10, T0 + 3), SMALL.perAccountPastTotal);
});

test('the total frees up as the day rolls, one wrong code at a time', () => {
  const attempts = new MemoryInviteAttempts({ ...SMALL, perAddress: 100 });
  for (let i = 0; i < SMALL.total; i++) assert.equal(attempts.address('ip:1.1.1.1', T0 + i * MINUTE).ok, true);
  assert.equal(attempts.address('ip:2.2.2.2', T0 + DAY - 1).ok, false, 'the first wrong code is still inside the day');
  assert.equal(attempts.address('ip:2.2.2.2', T0 + DAY).ok, true, 'once it is a day old, one place frees');
  assert.equal(attempts.address('ip:2.2.2.2', T0 + DAY).ok, false, 'and only one');
  assert.equal(attempts.address('ip:2.2.2.2', T0 + 2 * DAY + HOUR).ok, true, 'two days on, all of it');
});

test('a locked account waits for whichever comes first: its own oldest wrong code, or the total freeing up', () => {
  const attempts = new MemoryInviteAttempts({ ...SMALL, perAddress: 100 });
  for (let i = 0; i < SMALL.total; i++) attempts.address('ip:1.1.1.1', T0);
  assert.equal(wrongFrom(attempts, 'late', 2, T0 + HOUR), 2);
  const refused = attempts.account('late', T0 + 2 * HOUR);
  assert.deepEqual(refused, { ok: false, retryAfterSeconds: 22 * 3600 }, 'the total frees at T0 + a day, before late\'s own tries age out');
  assert.equal(attempts.account('late', T0 + DAY).ok, true);
});

test('a clock that steps back doesn\'t reopen anything', () => {
  const attempts = new MemoryInviteAttempts(SMALL);
  assert.equal(wrongFrom(attempts, 'sam', 10, T0), SMALL.perAccount);
  assert.equal(attempts.account('sam', T0 - DAY).ok, false);
  assert.equal(attempts.account('sam', T0 - 10 * DAY).ok, false);
});

test('accounts and addresses with nothing left in the day are forgotten', () => {
  const attempts = new MemoryInviteAttempts({ ...SMALL, total: 1000 });
  for (let i = 0; i < 50; i++) { attempts.account(`user-${i}`, T0); attempts.address(`ip:10.0.0.${i}`, T0); }
  assert.equal(attempts.tracked(), 100);
  attempts.account('someone', T0 + DAY + HOUR + 1);
  assert.equal(attempts.tracked(), 1);
});

test('IPv6 addresses count by their /56; IPv4-mapped addresses count as IPv4 (reviews 1 and 2)', () => {
  assert.equal(addressKey('203.0.113.7'), 'ip:203.0.113.7');
  assert.equal(addressKey('::ffff:203.0.113.7'), 'ip:203.0.113.7');
  assert.equal(addressKey('2001:db8:1:2:aaaa::1'), addressKey('2001:0db8:0001:0002:ffff:ffff:ffff:ffff'));
  assert.equal(addressKey('2001:db8:1:2::1'), addressKey('2001:db8:1:ff::1'), 'one /56');
  assert.notEqual(addressKey('2001:db8:1:100::1'), addressKey('2001:db8:1:200::1'), 'two /56s');
  assert.equal(addressKey('2001:db8::1'), 'ip6:2001:db8:0:00::/56');
  assert.equal(addressKey(undefined), 'ip:unknown');
  // third review, L3: every spelling of a mapped IPv4 is the IPv4, never one shared IPv6 key
  assert.equal(addressKey('::FFFF:203.0.113.7'), 'ip:203.0.113.7');
  assert.equal(addressKey('::ffff:cb00:7107'), 'ip:203.0.113.7', 'hex form');
  assert.equal(addressKey('0:0:0:0:0:ffff:203.0.113.7'), 'ip:203.0.113.7', 'full form');
  assert.equal(addressKey('0000:0000:0000:0000:0000:ffff:cb00:7107'), 'ip:203.0.113.7', 'full hex form');
  assert.equal(addressKey('64:ff9b::203.0.113.7'), 'ip:203.0.113.7', 'NAT64 well-known prefix');
  assert.equal(addressKey('64:ff9b::cb00:7107'), 'ip:203.0.113.7');
  assert.notEqual(addressKey('::ffff:c000:201'), addressKey('::1'), 'a mapped address no longer shares the loopback key');
  assert.equal(addressKey('::1'), 'ip6:0:0:0:00::/56');
  assert.equal(addressKey('::ffff:999.0.0.1'), 'ip:::ffff:999.0.0.1', 'not an address: its own key');
  assert.equal(addressKey('1::2::3'), 'ip:1::2::3');
});

test('1,000 addresses inside one /56 share one per-address cap', () => {
  const attempts = new MemoryInviteAttempts(SMALL);
  let through = 0;
  for (let i = 0; i < 1000; i++) if (attempts.address(addressKey(`2001:db8:1:${(i % 256).toString(16)}::${(i + 1).toString(16)}`), T0).ok) through++;
  assert.equal(through, SMALL.perAddress);
});
