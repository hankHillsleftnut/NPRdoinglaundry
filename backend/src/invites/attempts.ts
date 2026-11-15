import { DOOR_LIMITS } from '../doors/limits.js';

/**
 * Wrong invite codes, counted over a rolling day (change 51, F161).
 *
 * An 8-character code has 40 bits. That is only safe if nobody can make many
 * wrong guesses, and the per-person and per-address speed limits (limits.ts)
 * don't stop a guesser with many addresses. So every lookup of a well-formed
 * code on any invite door is counted here until it turns out right:
 *   - a total across everyone. Past it the public doors (the preview and the
 *     link page) answer "not live" without looking, and a signed-in account
 *     gets a few more wrong tries, so a person holding a real code can still
 *     sign in and use it while someone is hammering the doors;
 *   - per account. Past it the account's check and redeem are refused, for a
 *     right code too (or the lock would stop nothing), until its oldest wrong
 *     code is a day old;
 *   - per address, on the public doors only (a signed-in person on a busy
 *     network is judged by their account, never by their neighbours).
 * A right code gives its place back, so it never counts. A string that is not
 * a code (wrong length, wrong characters) is never looked up and never counts.
 *
 * A lookup is counted when it starts and uncounted when it comes back right,
 * so many requests at once can't slip past a limit together.
 *
 * In memory, like MemoryLimiter: the count starts again when the one Render
 * instance restarts, and a second instance would have a count of its own. The
 * research's call (state/research/invite-code-length-14nov.md §5): store it
 * only when there is more than one instance.
 *
 * Pure and clock-free: every call takes `now` (milliseconds). Nothing here
 * ever sees a code or a hash, only who is asking.
 */
export interface WrongCodeLimits {
  windowMs: number;
  total: number;
  perAccount: number;
  perAccountPastTotal: number;
  perAddress: number;
}

export type Admit =
  /** Go ahead and look the code up; call `right()` if it was one (calling it twice is harmless). */
  | { ok: true; right(): void }
  | { ok: false; retryAfterSeconds: number };

export interface InviteAttempts {
  /** Before a signed-in lookup (check, redeem). Refused: answer `rate_limited`. */
  account(userId: string, now: number): Admit;
  /** Before a public lookup (preview, link page). Refused: answer as for a code that isn't live, without looking. */
  address(address: string, now: number): Admit;
}

/**
 * The most wrong codes an attacker with this many addresses and accounts can
 * get through in any one day, from the limits alone. Either the total is never
 * reached (each address and account spends its own allowance), or it is, and
 * each account gets its few tries past it. The gate test checks the real
 * counter reaches exactly this, and computes the guessability bar from it.
 */
export function worstCaseWrongCodesPerDay(limits: WrongCodeLimits, attacker: { addresses: number; accounts: number }): number {
  const eachSpendsItsOwn = limits.perAddress * attacker.addresses + limits.perAccount * attacker.accounts;
  const totalThenAFewMore = limits.total + Math.min(limits.perAccountPastTotal, limits.perAccount) * attacker.accounts;
  return Math.min(eachSpendsItsOwn, totalThenAFewMore);
}

/** The chance that at least one of `guesses` random codes is one of `liveCodes`, out of `space` possible codes. */
export function chanceOfAnyHit(guesses: number, liveCodes: number, space: number): number {
  return -Math.expm1(guesses * Math.log1p(-liveCodes / space));
}

/** One counted lookup. `pastTotal`: it was let through after the total was spent, so it is not part of the total. */
type Entry = { at: number; pastTotal: boolean };

export class MemoryInviteAttempts implements InviteAttempts {
  /** Every counted lookup that is part of the total, oldest first. */
  private shared: Entry[] = [];
  private readonly accounts = new Map<string, Entry[]>();
  private readonly addresses = new Map<string, Entry[]>();
  /** The latest time seen: a clock stepping back is read as no time passing, so nothing reopens early. */
  private latest = Number.NEGATIVE_INFINITY;
  private lastSweep = Number.NEGATIVE_INFINITY;

  constructor(private readonly limits: WrongCodeLimits = DOOR_LIMITS.inviteWrongCodes) {}

  account(userId: string, at: number): Admit {
    const now = this.tick(at);
    const mine = this.recent(this.accounts, userId, now);
    if (mine.length >= this.limits.perAccount) return this.refuse(mine[mine.length - this.limits.perAccount]!.at, now);
    if (this.shared.length < this.limits.total) return this.count(now, false, this.accounts, userId, mine);
    // The total is spent: a few more tries for this account, counted apart so they don't hold the total shut.
    const pastTotal = mine.filter((e) => e.pastTotal);
    if (pastTotal.length < this.limits.perAccountPastTotal) return this.count(now, true, this.accounts, userId, mine);
    const ownFreesAt = pastTotal[pastTotal.length - this.limits.perAccountPastTotal]?.at ?? now;
    return this.refuse(Math.min(ownFreesAt, this.totalFreesAt(now)), now);
  }

  address(address: string, at: number): Admit {
    const now = this.tick(at);
    if (this.shared.length >= this.limits.total) return this.refuse(this.totalFreesAt(now), now);
    const mine = this.recent(this.addresses, address, now);
    if (mine.length >= this.limits.perAddress) return this.refuse(mine[mine.length - this.limits.perAddress]!.at, now);
    return this.count(now, false, this.addresses, address, mine);
  }

  /** How many accounts and addresses have a wrong code on record; for tests of forgetting. */
  tracked(): number {
    return this.accounts.size + this.addresses.size;
  }

  /** The time this call happens at, with everything older than a day dropped from the total. */
  private tick(at: number): number {
    const now = this.latest = Math.max(this.latest, at);
    const cutoff = now - this.limits.windowMs;
    let old = 0;
    while (old < this.shared.length && this.shared[old]!.at <= cutoff) old++;
    if (old > 0) this.shared = this.shared.slice(old);
    if (now - this.lastSweep >= DOOR_LIMITS.sweepEveryMs) {
      this.lastSweep = now;
      for (const map of [this.accounts, this.addresses]) {
        for (const [who, entries] of map) {
          const newest = entries[entries.length - 1];
          if (newest === undefined || newest.at <= cutoff) map.delete(who);
        }
      }
    }
    return now;
  }

  private recent(map: Map<string, Entry[]>, who: string, now: number): Entry[] {
    const entries = (map.get(who) ?? []).filter((e) => e.at > now - this.limits.windowMs);
    if (entries.length === 0) map.delete(who);
    else map.set(who, entries);
    return entries;
  }

  /** When the oldest lookup holding the total full is a day old (the total is full when this is asked). */
  private totalFreesAt(now: number): number {
    return this.shared[this.shared.length - this.limits.total]?.at ?? now;
  }

  private refuse(oldestAt: number, now: number): Admit {
    return { ok: false, retryAfterSeconds: Math.max(1, Math.ceil((oldestAt + this.limits.windowMs - now) / 1000)) };
  }

  private count(now: number, pastTotal: boolean, map: Map<string, Entry[]>, who: string, mine: Entry[]): Admit {
    const entry: Entry = { at: now, pastTotal };
    mine.push(entry);
    map.set(who, mine);
    if (!pastTotal) this.shared.push(entry);
    let counted = true;
    return {
      ok: true,
      right: () => {
        if (!counted) return;
        counted = false;
        // Whichever list is current by now: `recent` and `tick` replace the arrays as time passes.
        const list = map.get(who);
        const at = list?.lastIndexOf(entry) ?? -1;
        if (list && at >= 0) {
          list.splice(at, 1);
          if (list.length === 0) map.delete(who);
        }
        const inShared = this.shared.lastIndexOf(entry);
        if (inShared >= 0) this.shared.splice(inShared, 1);
      },
    };
  }
}

/**
 * The key one caller's address is counted under (review finding 2). IPv4 as is; an IPv4-mapped IPv6 address
 * (`::ffff:a.b.c.d` in any spelling: dotted or hex, short or full, and the NAT64 well-known prefix `64:ff9b::/96`)
 * as its IPv4 (third review, L3); any other IPv6 by its /56, the block one customer is usually handed,
 * so one caller can't spread guesses over a whole delegation. Anything unreadable keeps its own key.
 */
export function addressKey(ip: string | undefined): string {
  const raw = (ip ?? 'unknown').trim().toLowerCase();
  if (!raw.includes(':')) return `ip:${raw}`;
  const groups = ipv6Groups(raw.split('%')[0] ?? raw);
  if (!groups) return `ip:${raw}`;
  const n = groups.map((g) => parseInt(g, 16));
  const mapped = n.slice(0, 5).every((x) => x === 0) && n[5] === 0xffff;
  const nat64 = n[0] === 0x64 && n[1] === 0xff9b && n.slice(2, 6).every((x) => x === 0);
  if (mapped || nat64) {
    const [hi = 0, lo = 0] = n.slice(6);
    return `ip:${hi >> 8}.${hi & 0xff}.${lo >> 8}.${lo & 0xff}`;
  }
  // the /56: three whole groups and the high byte of the fourth (second review, finding 6: hosts and
  // tunnel brokers hand one customer a /56 or a /48, so a /64 key still let one person look like 256)
  const high = (groups[3] ?? '0').padStart(4, '0').slice(0, 2);
  return `ip6:${groups.slice(0, 3).map((g) => g.replace(/^0+(?=.)/, '')).join(':')}:${high}::/56`;
}

/** The eight hex groups of an IPv6 address (a dotted IPv4 tail becomes the last two), or null when it isn't one. */
function ipv6Groups(address: string): string[] | null {
  let text = address;
  const dotted = /^(.*:)(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(text);
  if (dotted) {
    const bytes = dotted.slice(2, 6).map(Number);
    if (bytes.some((b) => b > 255)) return null;
    const [a = 0, b = 0, c = 0, d = 0] = bytes;
    text = `${dotted[1]}${((a << 8) | b).toString(16)}:${((c << 8) | d).toString(16)}`;
  }
  const halves = text.split('::');
  if (halves.length > 2) return null;
  const [head = '', tail] = halves;
  const left = head ? head.split(':') : [];
  const right = tail !== undefined && tail !== '' ? tail.split(':') : [];
  const missing = tail !== undefined ? 8 - left.length - right.length : 0;
  if (tail !== undefined && missing < 1) return null;
  const groups = [...left, ...Array.from({ length: missing }, () => '0'), ...right];
  return groups.length === 8 && groups.every((g) => /^[0-9a-f]{1,4}$/.test(g)) ? groups : null;
}
