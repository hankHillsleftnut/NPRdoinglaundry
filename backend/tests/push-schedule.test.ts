/**
 * Change 52 (F157): when a "it's ready" push may go out. Pure: the caller
 * passes the time and the person's zone. Quiet hours are 21:00 to 08:00 in the
 * person's own zone (contract 07 §5.1); a push due at night waits for 08:00.
 */
import assert from 'node:assert/strict';
import test from 'node:test';
import { QUIET, expiresAt, isRealZone, localDay, localMinutes, notBefore, pickForToday } from '../src/push/schedule.js';

const at = (iso: string) => Date.parse(iso);
const iso = (ms: number) => new Date(ms).toISOString();

test('quiet hours are 21:00 to 08:00, as the contract and the preferences door say', () => {
  assert.deepEqual(QUIET, { startMinutes: 21 * 60, endMinutes: 8 * 60, start: '21:00', end: '08:00' });
});

test('the local clock and day are the zone\'s, not the server\'s', () => {
  assert.equal(localMinutes(at('2026-11-14T20:30:00Z'), 'America/Los_Angeles'), 12 * 60 + 30);
  assert.equal(localDay(at('2026-11-15T03:00:00Z'), 'America/Los_Angeles'), '2026-11-14');
  assert.equal(localDay(at('2026-11-14T20:00:00Z'), 'Asia/Kolkata'), '2026-11-15');
  assert.equal(localMinutes(at('2026-11-14T20:00:00Z'), 'Asia/Kolkata'), 1 * 60 + 30);
});

test('by day a push goes now; at night it waits for 08:00 local', () => {
  // 14:00 in Los Angeles
  assert.equal(notBefore(at('2026-11-14T22:00:00Z'), 'America/Los_Angeles'), at('2026-11-14T22:00:00Z'));
  // 07:59 is still night; 08:00 is day
  assert.equal(iso(notBefore(at('2026-11-14T15:59:00Z'), 'America/Los_Angeles')), '2026-11-14T16:00:00.000Z');
  assert.equal(iso(notBefore(at('2026-11-14T16:00:00Z'), 'America/Los_Angeles')), '2026-11-14T16:00:00.000Z');
  // 20:59 goes; 21:00 waits for tomorrow 08:00
  assert.equal(iso(notBefore(at('2026-11-15T04:59:00Z'), 'America/Los_Angeles')), '2026-11-15T04:59:00.000Z');
  assert.equal(iso(notBefore(at('2026-11-15T05:00:00Z'), 'America/Los_Angeles')), '2026-11-15T16:00:00.000Z');
  // 02:30 in Kolkata (a half-hour zone) waits for 08:00 IST = 02:30Z
  assert.equal(iso(notBefore(at('2026-11-14T21:00:00Z'), 'Asia/Kolkata')), '2026-11-15T02:30:00.000Z');
});

test('the night the clocks change still ends at 08:00 on the wall', () => {
  // US clocks go back on 1 Nov 2026: 23:00 PDT on 31 Oct waits for 08:00 PST (16:00Z), ten hours later not nine
  assert.equal(iso(notBefore(at('2026-11-01T06:00:00Z'), 'America/Los_Angeles')), '2026-11-01T16:00:00.000Z');
  // and forward on 8 Mar 2026: 23:00 PST on 7 Mar waits for 08:00 PDT (15:00Z)
  assert.equal(iso(notBefore(at('2026-03-08T07:00:00Z'), 'America/Los_Angeles')), '2026-03-08T15:00:00.000Z');
});

test('only a real IANA zone counts', () => {
  for (const z of ['America/Los_Angeles', 'Asia/Kolkata', 'UTC', 'Europe/London']) assert.ok(isRealZone(z), z);
  for (const z of ['', 'Mars/Olympus', 'PST8', '../etc', null, undefined, 'a'.repeat(80)]) assert.ok(!isRealZone(z as string), String(z));
});

test('an episode keeps for 48 hours; a brief only until the end of its own day', () => {
  const ready = at('2026-11-14T22:00:00Z'); // 14:00 Saturday in Los Angeles
  assert.equal(iso(expiresAt('episodeReady', ready, 'America/Los_Angeles')), '2026-11-16T22:00:00.000Z');
  assert.equal(iso(expiresAt('briefReady', ready, 'America/Los_Angeles')), '2026-11-15T08:00:00.000Z');
});

test('one a day: the episode goes before the brief, the newest of a kind first, and the rest are named', () => {
  const rows = [
    { id: 'b1', kind: 'briefReady' as const, createdAt: 5 },
    { id: 'e1', kind: 'episodeReady' as const, createdAt: 1 },
    { id: 'e2', kind: 'episodeReady' as const, createdAt: 3 },
  ];
  const { send, rest } = pickForToday(rows);
  assert.equal(send.id, 'e2');
  assert.deepEqual(rest.map((r) => r.id).sort(), ['b1', 'e1']);
  assert.equal(pickForToday([rows[0]!]).send.id, 'b1');
});
