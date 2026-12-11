import { test } from 'node:test';
import assert from 'node:assert/strict';

// Config placeholders come from tests/support/env.ts (npm test --import).

test('one Google sign-in covers Docs, Gmail, YouTube and Calendar, read-only', async () => {
  const { GOOGLE_COMBINED_MEMBERS, getOAuthProvider } = await import('../src/services/oauth-providers.js');
  assert.deepEqual([...GOOGLE_COMBINED_MEMBERS], ['google_docs', 'gmail', 'youtube', 'google_calendar']);
  const google = getOAuthProvider('google');
  assert.ok(google.scopes.includes('https://www.googleapis.com/auth/calendar.readonly'));
  assert.ok(google.scopes.every((s: string) => !/auth\/(calendar|gmail\.modify|drive)$/.test(s)), 'no write access anywhere');
  for (const member of GOOGLE_COMBINED_MEMBERS) {
    assert.ok(getOAuthProvider(member), `${member} has its own provider entry for its connection`);
  }
});

// B70 (16 Nov, rec-1420): Docs, Calendar and YouTube connected, Gmail never did. Google's consent lets each
// permission be unticked; a member that was not granted gets no connection (and no read that can only fail).
test('B70: only the members the person granted are connected; no scope list means all, as before', async () => {
  const { GOOGLE_COMBINED_MEMBERS, getOAuthProvider, grantedMemberIds } = await import('../src/services/oauth-providers.js');
  const G = 'https://www.googleapis.com/auth/';
  const identity = `openid ${G}userinfo.email`;
  const all = `${identity} ${G}drive.readonly ${G}documents.readonly ${G}gmail.readonly ${G}youtube.readonly ${G}calendar.readonly`;
  for (const asked of ['google', 'gmail', 'google_docs']) {
    const google = getOAuthProvider(asked);
    assert.deepEqual(grantedMemberIds(google, all), [...GOOGLE_COMBINED_MEMBERS]);
    assert.deepEqual(grantedMemberIds(google, all.replace(`${G}gmail.readonly `, '')), ['google_docs', 'youtube', 'google_calendar'], 'Gmail unticked');
    assert.deepEqual(grantedMemberIds(google, `${identity} ${G}drive.readonly ${G}calendar.readonly`), ['google_calendar'], 'Docs needs both of its scopes');
    assert.deepEqual(grantedMemberIds(google, identity), [], 'nothing but sign-in was granted');
    for (const none of [undefined, null, '', '   ', 42]) assert.deepEqual(grantedMemberIds(google, none), [...GOOGLE_COMBINED_MEMBERS]);
  }
  // a provider that is not a bundle is itself, whatever the scope answer says
  assert.deepEqual(grantedMemberIds({ id: 'spotify' }, 'user-library-read'), ['spotify']);
});

// Review of #410: a member this server has no provider entry for must never count as granted.
test('B70: an unknown bundle member is never granted, with or without a scope list', async () => {
  const { grantedMemberIds } = await import('../src/services/oauth-providers.js');
  const G = 'https://www.googleapis.com/auth/';
  const everything = `openid ${G}userinfo.email ${G}drive.readonly ${G}documents.readonly ${G}gmail.readonly ${G}youtube.readonly ${G}calendar.readonly`;
  const bundle = { id: 'google', memberProviderIds: ['gmail', 'google_photos', 'constructor', '__proto__', 'google_calendar'] };
  for (const scope of [everything, `${everything} ${G}photoslibrary.readonly`, undefined, '', null]) {
    assert.deepEqual(grantedMemberIds(bundle, scope), ['gmail', 'google_calendar']);
  }
  assert.deepEqual(grantedMemberIds({ id: 'google', memberProviderIds: ['google_photos'] }, everything), []);
  assert.deepEqual(grantedMemberIds({ id: 'google', memberProviderIds: [] }, everything), []);
  // a member is checked against its own scopes, not the bundle's: Gmail alone is granted by Gmail's scope alone
  assert.deepEqual(grantedMemberIds({ id: 'google', memberProviderIds: ['gmail', 'youtube'] }, `openid ${G}gmail.readonly`), ['gmail']);
});

test('withoutMembers: a dropped member leaves the consent scopes and the fan-out; shared and identity scopes stay', async () => {
  const { getOAuthProvider, withoutMembers } = await import('../src/services/oauth-providers.js');
  const google = getOAuthProvider('google_calendar');
  const trimmed = withoutMembers(google, ['gmail']);
  assert.deepEqual([...trimmed.memberProviderIds!], ['google_docs', 'youtube', 'google_calendar']);
  assert.deepEqual(trimmed.scopes, google.scopes.filter((s: string) => !s.endsWith('gmail.readonly')));
  assert.equal(trimmed.id, 'google_calendar');
  assert.equal(withoutMembers(google, []), google);
  const spotify = getOAuthProvider('spotify');
  assert.equal(withoutMembers(spotify, ['gmail']), spotify, 'a provider with no members is unchanged');
});
