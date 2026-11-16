/**
 * The bar for shorter invite codes (change 51, F156/F161), declared in
 * tests/fixtures/gates/invite-code.json before any code was written.
 *
 * G1 and G2 are sums, done here from the limits the server really runs
 * (DOOR_LIMITS), never from a number typed into the test: loosen a limit and
 * a test goes red. G3 drives the real counter with the attacker the bar names.
 * C1, C2, C3 and C5 need the doors and a database: invite-short-codes.test.ts.
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { DOOR_LIMITS } from '../src/doors/limits.js';
import { chanceOfAnyHit, MemoryInviteAttempts, worstCaseWrongCodesPerDay, type WrongCodeLimits } from '../src/invites/attempts.js';
import { CODE_LENGTHS, codeSpace, DEFAULT_MINT_LENGTH, hashCode, inviteCodeLength, MINT_ATTEMPTS, newCode, withFreshCodes } from '../src/invites/codes.js';

type Bar = { id: string; what: string; max?: number; min?: number; pass_rate?: number };
const GATE = JSON.parse(readFileSync(join(__dirname, 'fixtures', 'gates', 'invite-code.json'), 'utf8')) as {
  assumptions: { live_codes: number[]; attacker_single: { addresses: number; accounts: number }; attacker_distributed: { addresses: number; accounts: number } };
  bars: Bar[];
};
const bar = (id: string) => GATE.bars.find((b) => b.id === id)!;
const LIMITS = DOOR_LIMITS.inviteWrongCodes;
const T0 = 1_800_000_000_000;
const HOUR = 3_600_000;
const DAY = 24 * HOUR;
/** The worst case for the sums: every live code is a short one, so the attacker guesses in the smallest space. */
const SPACE = codeSpace(Math.min(...CODE_LENGTHS) as 8);
const MOST_LIVE = Math.max(...GATE.assumptions.live_codes);

test('the gate file names every bar the research set', () => {
  assert.deepEqual(GATE.bars.map((b) => b.id), ['G1', 'G2', 'G3', 'G4', 'G5', 'C1', 'C2', 'C3', 'C4', 'C5', 'U1']);
  assert.equal(MOST_LIVE, 10_000);
  assert.deepEqual(GATE.assumptions.attacker_distributed, { addresses: 1000, accounts: 1000 });
});

test('G1: 1,000 addresses and 1,000 accounts against 10,000 live codes have under a 1 in 1,000 chance a day, from the shipped limits', () => {
  const guesses = worstCaseWrongCodesPerDay(LIMITS, GATE.assumptions.attacker_distributed);
  const p = chanceOfAnyHit(guesses, MOST_LIVE, SPACE);
  assert.ok(p <= bar('G1').max!, `G1: ${p} is over ${bar('G1').max}`);
  // The sum is the textbook one, not something the helper could quietly weaken.
  assert.ok(Math.abs(p - (1 - (1 - MOST_LIVE / SPACE) ** guesses)) < 1e-9);
  assert.ok(p > 0, 'and it is a real number, not zero by accident');
});

test('G2: one address with one account has under a 1 in 100,000 chance a day, from the shipped limits', () => {
  const guesses = worstCaseWrongCodesPerDay(LIMITS, GATE.assumptions.attacker_single);
  const p = chanceOfAnyHit(guesses, MOST_LIVE, SPACE);
  assert.ok(p <= bar('G2').max!, `G2: ${p} is over ${bar('G2').max}`);
});

test('G1 and G2 bite: the same sums fail when a limit is loosened', () => {
  const many = GATE.assumptions.attacker_distributed;
  const one = GATE.assumptions.attacker_single;
  const p = (limits: WrongCodeLimits, who: typeof many) => chanceOfAnyHit(worstCaseWrongCodesPerDay(limits, who), MOST_LIVE, SPACE);
  assert.ok(p({ ...LIMITS, total: 5_000_000, perAccountPastTotal: 30 }, many) > bar('G1').max!, 'no real total cap: G1 fails');
  assert.ok(p({ ...LIMITS, perAddress: LIMITS.total }, one) > bar('G2').max!, 'no per-address cap: G2 fails');
  // And the sum of today's server (per-address limits only, about 10,000 a day each) fails G1, as the research found.
  assert.ok(chanceOfAnyHit(10_000 * many.addresses, MOST_LIVE, SPACE) > bar('G1').max!);
});

/** Everything the attacker can do in one instant: each address and each account tries until it is refused. Returns how many wrong codes got through. */
function hammer(attempts: MemoryInviteAttempts, who: { addresses: number; accounts: number }, now: number, order: 'addresses first' | 'accounts first'): number {
  let wrong = 0;
  const addresses = () => { for (let a = 0; a < who.addresses; a++) while (attempts.address(`ip:10.0.${a >> 8}.${a & 255}`, now).ok) wrong++; };
  const accounts = () => { for (let u = 0; u < who.accounts; u++) while (attempts.account(`user-${u}`, now).ok) wrong++; };
  if (order === 'addresses first') { addresses(); accounts(); } else { accounts(); addresses(); }
  return wrong;
}

test('G3: the real counter lets 1,000 addresses and 1,000 accounts make at most 10,000 wrong guesses a day', () => {
  const who = GATE.assumptions.attacker_distributed;
  const bound = worstCaseWrongCodesPerDay(LIMITS, who);
  assert.ok(bound <= bar('G3').max!, `the sum allows ${bound}`);
  const best = hammer(new MemoryInviteAttempts(), who, T0, 'addresses first');
  assert.equal(best, bound, 'the attacker\'s best order reaches the sum exactly: the sum is tight');
  assert.ok(best <= bar('G3').max!);
  const other = hammer(new MemoryInviteAttempts(), who, T0, 'accounts first');
  assert.ok(other <= bound, `the other order gets ${other}`);
  // Trying again later the same day gets nothing more.
  const attempts = new MemoryInviteAttempts();
  const first = hammer(attempts, who, T0, 'addresses first');
  assert.equal(hammer(attempts, who, T0 + 12 * HOUR, 'accounts first'), 0);
  assert.equal(first, bound);
});

test('G3 over two days: no 24 hours holds more than the day\'s allowance, however the tries are spread', () => {
  const who = GATE.assumptions.attacker_distributed;
  const attempts = new MemoryInviteAttempts();
  const perHour: number[] = [];
  for (let hour = 0; hour < 48; hour++) perHour.push(hammer(attempts, who, T0 + hour * HOUR, hour % 2 ? 'accounts first' : 'addresses first'));
  for (let start = 0; start + 24 <= perHour.length; start++) {
    const inWindow = perHour.slice(start, start + 24).reduce((a, b) => a + b, 0);
    assert.ok(inWindow <= bar('G3').max!, `hours ${start} to ${start + 24}: ${inWindow}`);
  }
  assert.ok(perHour.slice(24).some((n) => n > 0), 'and the allowance does come back as the day rolls');
});

test('G3 bites: without the total cap the same attacker gets far more', () => {
  const who = GATE.assumptions.attacker_distributed;
  const noCap = new MemoryInviteAttempts({ ...LIMITS, total: Number.MAX_SAFE_INTEGER });
  assert.ok(hammer(noCap, who, T0, 'addresses first') > bar('G3').max!);
});

test('G4: an account is locked after 30 wrong codes in a day', () => {
  assert.ok(LIMITS.perAccount <= bar('G4').max!);
  assert.ok(LIMITS.perAccountPastTotal <= LIMITS.perAccount);
  const attempts = new MemoryInviteAttempts();
  let wrong = 0;
  while (attempts.account('one-person', T0 + wrong).ok) wrong++;
  assert.equal(wrong, LIMITS.perAccount);
  assert.ok(wrong <= bar('G4').max!);
  assert.equal(LIMITS.windowMs, DAY, 'and a day is a day');
});

test('G5 and U1: a new code is 8 or 13 characters, never under 40 bits, and 13 unless the setting says exactly 8', () => {
  assert.deepEqual([...CODE_LENGTHS], [8, 13]);
  for (const length of CODE_LENGTHS) {
    assert.ok(Math.log2(codeSpace(length)) >= bar('G5').min!, `${length} characters`);
    assert.equal(newCode(undefined, length).length, length);
  }
  assert.equal(DEFAULT_MINT_LENGTH, 13, 'the server keeps making long codes until the founder flips the setting');
  assert.equal(inviteCodeLength(undefined), 13);
  assert.equal(inviteCodeLength(''), 13);
  assert.equal(inviteCodeLength('13'), 13);
  assert.equal(inviteCodeLength('8'), 8);
  assert.equal(inviteCodeLength(' 8 '), 8);
  for (const odd of ['6', '08', '8.0', '10', 'eight', '0', '-8', '80', 'true']) assert.equal(inviteCodeLength(odd), 13, `"${odd}" is not a length we make: the long one`);
  assert.ok(inviteCodeLength('8') <= bar('U1').max!, 'U1: once flipped, a new code is 8 characters to type');
});

test('a short code uses all 40 bits evenly: every character of the alphabet turns up in every place', () => {
  const seen = Array.from({ length: 8 }, () => new Set<string>());
  for (let i = 0; i < 4000; i++) [...newCode(undefined, 8)].forEach((ch, at) => seen[at]!.add(ch));
  for (const [at, chars] of seen.entries()) assert.equal(chars.size, 32, `place ${at + 1}`);
  // 40 bits from exactly 5 bytes: the same bytes give the same code, different bytes a different one.
  const from = (n: number) => newCode((len) => { const b = Buffer.alloc(len); b.writeUInt32BE(n, len - 4); return b; }, 8);
  assert.equal(from(7), from(7));
  assert.notEqual(from(7), from(8));
  assert.equal(new Set(Array.from({ length: 5000 }, (_, i) => from(i))).size, 5000);
});

test('C4: a million short codes, minted three at a time through the retry with clashes forced, never fail a redeem', async () => {
  // The database's UNIQUE (code_hash), in memory: a batch with a hash already there fails whole, as the one-transaction redeem does.
  const stored = new Set<string>();
  const insert = async (hashes: string[]) => {
    if (new Set(hashes).size !== hashes.length || hashes.some((h) => stored.has(h))) throw Object.assign(new Error('redeem_invite failed (23505)'), { code: '23505' });
    for (const h of hashes) stored.add(h);
  };
  // Every 1,500th code replays the bytes of the code before it: a certain clash, far more often than chance ever would.
  let calls = 0;
  let last = Buffer.alloc(5);
  const random = (n: number) => {
    calls++;
    if (calls % 1500 === 0) return Buffer.from(last);
    const b = Buffer.alloc(n);
    b.writeUInt32BE(calls, n - 4);
    last = b;
    return b;
  };
  const redeems = Math.ceil(1_000_000 / 3);
  let clashes = 0;
  let failed = 0;
  for (let i = 0; i < redeems; i++) {
    let tries = 0;
    try {
      await withFreshCodes(() => [newCode(random, 8), newCode(random, 8), newCode(random, 8)].map(hashCode), (hashes) => { tries++; return insert(hashes); });
    } catch {
      failed++;
    }
    clashes += tries - 1;
  }
  assert.equal(failed / redeems, 1 - bar('C4').pass_rate!, 'no redeem failed');
  assert.equal(stored.size, redeems * 3, 'and every one got its three codes');
  assert.ok(stored.size >= 1_000_000);
  assert.ok(clashes > 500, `the clashes were real (${clashes})`);
});

test('the retry gives up after a few tries, only retries a clash, and says nothing about the codes', async () => {
  let tries = 0;
  const clash = () => Object.assign(new Error('create_invites failed (23505)'), { code: '23505' });
  await assert.rejects(withFreshCodes(() => ++tries, async () => { throw clash(); }), /23505/);
  assert.equal(tries, MINT_ATTEMPTS, 'a clash every time: it stops');
  assert.ok(MINT_ATTEMPTS >= 3 && MINT_ATTEMPTS <= 5);
  tries = 0;
  await assert.rejects(withFreshCodes(() => ++tries, async () => { throw Object.assign(new Error('create_invites failed (57014)'), { code: '57014' }); }), /57014/);
  assert.equal(tries, 1, 'any other failure is not retried');
  tries = 0;
  assert.equal(await withFreshCodes(() => ++tries, async (n) => { if (n < 3) throw clash(); return `made on try ${n}`; }), 'made on try 3');
});
