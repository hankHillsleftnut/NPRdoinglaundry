import { createCipheriv, createDecipheriv, createHash, hkdfSync, randomBytes } from 'node:crypto';

/**
 * Invite codes (BE0.12, contract 00 §4; two lengths since change 51, F161).
 *
 * A code is Crockford base32, 8 characters (40 random bits) or 13 (65 bits);
 * the link is `<base>/i/<code>`, and the code and the link are the same secret.
 * Which of the two it is, is told by its length alone: both are hashed the
 * same way and looked up in the same column, so an old 13-character code works
 * for ever. New codes are 13 unless the server is set to make 8
 * (INVITE_CODE_LENGTH, `inviteCodeLength` below). A short code is only safe
 * because wrong guesses are counted (attempts.ts).
 *
 * Only `sha256(normalised code)` is stored; while an invite is unused its code
 * is also kept sealed (AES-256-GCM, key from INVITE_CODE_KEY) so "your
 * invites" can show the link again. Never log a code, a link or a hash.
 *
 * Pure: randomness and the key are passed in.
 */
export const CODE_LENGTHS = [8, 13] as const;
export type CodeLength = (typeof CODE_LENGTHS)[number];
/** What new codes are until the founder sets INVITE_CODE_LENGTH=8 (after the app that can type 8 is on phones). */
export const DEFAULT_MINT_LENGTH: CodeLength = 13;
const CROCKFORD = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

/** How many codes of this length there are: 32 to the power of the length. */
export function codeSpace(length: CodeLength): number {
  return CROCKFORD.length ** length;
}

/** Each person who gets in receives this many single-use invites (founder, 21 Oct; kept by F262, 14 Nov). */
export const INVITES_EACH = 3;

/**
 * How many codes a person gets to pass on when they are let in: MEMBER_INVITES_PER_PERSON. Unset or empty is
 * INVITES_EACH (3; F262 supersedes F254: "people have three invite codes if I send it to them. That's fine").
 * 0 turns referrals off. A whole number 0–10 is used as is; anything else unreadable is 0, so a typo in the
 * setting can never hand out more codes than the founder meant. Only new redeems get codes.
 */
export function memberInvitesPerPerson(setting: string | undefined): number {
  const text = setting?.trim() ?? '';
  if (text === '') return INVITES_EACH;
  const value = Number(text);
  return Number.isInteger(value) && value >= 0 && value <= 10 ? value : 0;
}

/**
 * The length of new codes from the INVITE_CODE_LENGTH setting: 8 only when it
 * says exactly "8". Unset, empty, "13" or anything unreadable is 13, so a typo
 * in the setting can never make codes shorter than the founder meant.
 */
export function inviteCodeLength(setting: string | undefined): CodeLength {
  return setting?.trim() === '8' ? 8 : DEFAULT_MINT_LENGTH;
}

/**
 * 5 bits a character. 13 characters are 65 bits read from 9 random bytes (72
 * bits, as always); 8 characters are 40 bits, exactly 5 bytes. Every code of
 * the length is equally likely.
 */
export function newCode(random: (n: number) => Buffer = randomBytes, length: CodeLength = DEFAULT_MINT_LENGTH): string {
  const bytes = random(length === 13 ? 9 : 5);
  let bits = 0n;
  for (const b of bytes) bits = (bits << 8n) | BigInt(b);
  let out = '';
  for (let i = 0; i < length; i++) {
    out += CROCKFORD[Number(bits & 31n)];
    bits >>= 5n;
  }
  return out;
}

/**
 * What a person typed or a link carried, as the code it names, or null if it
 * can't be one: case-insensitive, dashes and spaces ignored, and Crockford's
 * look-alikes read as digits (O → 0, I and L → 1). After that it must be 8 or
 * 13 characters of the alphabet; any other length is not a code.
 */
export function normaliseCode(input: string): string | null {
  if (input.length > 64) return null;
  const s = input.toUpperCase().replace(/[\s-]/g, '').replace(/O/g, '0').replace(/[IL]/g, '1');
  if (!(CODE_LENGTHS as readonly number[]).includes(s.length)) return null;
  for (const ch of s) if (!CROCKFORD.includes(ch)) return null;
  return s;
}

export function hashCode(normalised: string): string {
  return createHash('sha256').update(normalised, 'utf8').digest('hex');
}

/** `7KQ2-M9XD` (or `7KQ2-M9XD-4RTA-B` for a 13-character one): the code as people read it. */
export function displayCode(code: string): string {
  return code.match(/.{1,4}/g)!.join('-');
}

export function inviteLink(baseUrl: string, code: string): string {
  return `${baseUrl.replace(/\/+$/, '')}/i/${code}`;
}

function sealKey(key: string): Buffer {
  return Buffer.from(hkdfSync('sha256', key, 'retrospect-invite-codes', 'aes-256-gcm', 32));
}

export function sealCode(code: string, key: string, random: (n: number) => Buffer = randomBytes): string {
  const iv = random(12);
  const cipher = createCipheriv('aes-256-gcm', sealKey(key), iv);
  const body = Buffer.concat([cipher.update(code, 'utf8'), cipher.final()]);
  return [iv, cipher.getAuthTag(), body].map((b) => b.toString('base64url')).join('.');
}

export function openCode(sealed: string, key: string): string {
  const [iv, tag, body] = sealed.split('.').map((p) => Buffer.from(p, 'base64url'));
  if (!iv || !tag || !body) throw new Error('openCode: malformed');
  const decipher = createDecipheriv('aes-256-gcm', sealKey(key), iv);
  decipher.setAuthTag(tag);
  return Buffer.concat([decipher.update(body), decipher.final()]).toString('utf8');
}

/** n fresh invites: the plain codes (shown once, by whoever made them), their hashes and sealed copies. */
export function mintCodes(n: number, key: string, random: (n: number) => Buffer = randomBytes, length: CodeLength = DEFAULT_MINT_LENGTH) {
  const codes = Array.from({ length: n }, () => newCode(random, length));
  return { codes, hashes: codes.map(hashCode), sealed: codes.map((c) => sealCode(c, key, random)) };
}

/** How many times making codes is tried when the database says one already exists. */
export const MINT_ATTEMPTS = 4;

/** Postgres's unique_violation, as the store passes it on (`invites.code_hash` is UNIQUE). */
const isClash = (err: unknown) => typeof err === 'object' && err !== null && (err as { code?: unknown }).code === '23505';

/**
 * Runs `run` with freshly made codes, and again with new ones if the database
 * refuses them as a clash. At 13 characters two codes never meet; at 8 it is
 * rare but real (about 1 in 22,000 across 10,000 live codes), and without this
 * a clash would fail a person's whole redeem. Each try is one transaction in
 * the database, so a refused try leaves nothing behind. Anything other than a
 * clash, and a clash on the last try, is thrown as it came.
 */
export async function withFreshCodes<M, T>(mint: () => M, run: (fresh: M) => Promise<T>): Promise<T> {
  for (let attempt = 1; ; attempt++) {
    try {
      return await run(mint());
    } catch (err) {
      if (attempt >= MINT_ATTEMPTS || !isClash(err)) throw err;
    }
  }
}
