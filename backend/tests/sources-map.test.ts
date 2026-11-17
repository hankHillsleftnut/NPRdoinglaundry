import assert from 'node:assert/strict';
import test from 'node:test';
import { INTEGRATION_CATALOG } from '../src/services/integration-catalog.js';
import { FRESH_GRANT_MAX_MS, problemLine, sourceStatus, toSource, order } from '../src/sources/map.js';
import type { SourceConnection } from '../src/sources/store.js';

const entry = INTEGRATION_CATALOG.find((e) => e.id === 'google_calendar')!;
const row: SourceConnection = { id: 'connection', provider_id: entry.id, status: 'connected', disconnected_at: null, integration_sync_states: null, integration_jobs: [], hasData: true };

test('every stored status, disconnect precedence, availability and active job branch', () => {
  assert.equal(sourceStatus(entry, null), 'notConnected');
  for (const availability of ['available', 'export_import', 'in_development', 'approval_required', 'verification_required', 'access_review'] as const) {
    const e = { ...entry, availability };
    const expected = ['available', 'export_import'].includes(availability) ? 'notConnected' : 'comingSoon';
    assert.equal(sourceStatus(e, null), expected);
    assert.equal(sourceStatus(e, { ...row, status: 'disconnected' }), expected);
    assert.equal(sourceStatus(e, { ...row, disconnected_at: '2026-10-20T00:00:00Z' }), expected);
    assert.equal(sourceStatus(e, row), 'connected');
  }
  for (const status of ['action_required', 'expired', 'error', 'unexpected']) assert.equal(sourceStatus(entry, { ...row, status }), status === 'unexpected' ? 'unknown' : 'needsYou');
  assert.equal(sourceStatus(phone, { ...row, status: 'action_required' }), 'unknown');
  for (const status of ['queued', 'leased', 'running', 'completed', 'failed', 'cancelled']) assert.equal(sourceStatus(entry, row, null, [{ status }]), ['queued', 'leased', 'running'].includes(status) ? 'syncing' : 'connected');
  for (const consecutive_failures of [2, 3, 4]) assert.equal(sourceStatus(entry, row, { last_attempt_at: null, last_success_at: null, last_error: null, consecutive_failures }, [{ status: 'running' }]), consecutive_failures >= 3 ? 'needsYou' : 'syncing');
});

const phone = INTEGRATION_CATALOG.find((e) => e.collectionMode === 'native_ios')!;
const file = INTEGRATION_CATALOG.find((e) => e.collectionMode === 'data_export')!;
const syncOf = (over = {}) => ({ last_attempt_at: '2026-10-19T00:30:00Z', last_success_at: null, last_error: 'PRIVATE_PROVIDER_ERROR', consecutive_failures: 0, ...over });

test('problem lines follow what the stored state can tell apart, never provider words', () => {
  const failing = syncOf({ consecutive_failures: 3 });
  assert.equal(problemLine(entry, row, failing), 'stopped reading on monday');
  assert.equal(problemLine(entry, row, failing, 'America/Los_Angeles'), 'stopped reading on sunday');
  assert.equal(problemLine(entry, row, { ...failing, last_attempt_at: null }), 'stopped reading');
  // account: expired or reconnect-pending means sign in, even with an old error left on the sync row
  assert.equal(problemLine(entry, { ...row, status: 'expired' }, syncOf()), 'needs you to sign in again');
  assert.equal(problemLine(entry, { ...row, status: 'action_required' }, syncOf()), 'needs you to sign in again');
  assert.equal(problemLine(entry, { ...row, status: 'action_required' }, null), 'needs you to sign in again');
  assert.equal(problemLine(entry, { ...row, status: 'error' }, syncOf()), 'stopped reading on monday');
  // on-phone and file: no sign-in exists, and action_required is just pending
  for (const e of [phone, file]) {
    assert.equal(problemLine(e, { ...row, status: 'action_required' }, null), undefined);
    assert.equal(sourceStatus(e, { ...row, status: 'action_required' }), 'unknown');
    assert.equal(toSource(e, { ...row, status: 'action_required' }).problem, null);
    assert.equal(problemLine(e, { ...row, status: 'expired' }, syncOf()), 'stopped reading on monday');
    assert.equal(problemLine(e, { ...row, status: 'error' }, syncOf()), 'stopped reading on monday');
    assert.equal(problemLine(e, { ...row, status: 'action_required' }, syncOf({ consecutive_failures: 3 })), 'stopped reading on monday');
  }
  assert.equal(toSource(entry, { ...row, status: 'expired' }, 'UTC').status, 'needsYou');
});

test('where, shared grant, data, dates, nullable connection and stable order', () => {
  for (const e of INTEGRATION_CATALOG) {
    const source = toSource(e, null);
    assert.equal(source.where, { native_ios: 'onPhone', oauth_api: 'account', data_export: 'file' }[e.collectionMode]);
    assert.equal(source.sharedGrant, ['google_calendar', 'google_docs', 'gmail', 'youtube'].includes(e.id) ? 'google' : null);
    assert.equal(source.hasData, false);
    assert.equal(source.lastReadAt, null);
    assert.ok(source.reads);
  }
  assert.equal(toSource(entry, row).hasData, true);
  assert.equal(toSource(entry, { ...row, hasData: false }).hasData, false);
  assert.equal(toSource(entry, { ...row, integration_sync_states: { last_attempt_at: null, last_success_at: '2026-10-21T08:58:00+01:00', last_error: null, consecutive_failures: 0 } }).lastReadAt, '2026-10-21T07:58:00.000Z');
  assert.equal(toSource({ ...entry, collectionMode: 'other' as typeof entry.collectionMode }, row).where, 'unknown');
  const health = toSource(INTEGRATION_CATALOG[0]!, row);
  const calendar = toSource(entry, row);
  const youtube = { ...toSource(INTEGRATION_CATALOG.find((e) => e.id === 'youtube')!, null), status: 'needsYou' as const };
  assert.deepEqual(order([youtube, calendar, health]).map((s) => s.id), ['healthkit', 'google_calendar', 'youtube']);
});

test('offered flips an unavailable source from comingSoon to notConnected, never touching a connection row', () => {
  const spotify = INTEGRATION_CATALOG.find((e) => e.id === 'spotify')!;
  assert.equal(sourceStatus(spotify, null), 'comingSoon');
  assert.equal(sourceStatus(spotify, null, undefined, undefined, false), 'comingSoon');
  assert.equal(sourceStatus(spotify, null, undefined, undefined, true), 'notConnected');
  assert.equal(toSource(spotify, null, 'UTC', true).status, 'notConnected');
  assert.equal(toSource(spotify, null).status, 'comingSoon');
  const connected = { ...row, provider_id: 'spotify' };
  assert.equal(sourceStatus(spotify, connected, undefined, undefined, true), 'connected');
  assert.equal(sourceStatus(spotify, connected, undefined, undefined, false), 'connected');
});

// B70 (16 Nov, rec-1420): right after Google consent every Google row read "needs you", so the app offered
// "connect" again and the founder connected three times. A fresh grant with its first read queued is syncing.
test('B70: a fresh account grant with its first read waiting or running is syncing, not needs-you', () => {
  const NOW = Date.parse('2026-11-16T22:30:00.000Z');
  const ago = (minutes: number) => new Date(NOW - minutes * 60_000).toISOString();
  const account = INTEGRATION_CATALOG.find((e) => e.collectionMode === 'oauth_api')!;
  const phone = INTEGRATION_CATALOG.find((e) => e.collectionMode === 'native_ios')!;
  const fresh = { id: 'c1', provider_id: account.id, status: 'action_required', disconnected_at: null, integration_sync_states: null, hasData: false };
  const status = (row: SourceConnection, entry = account) => sourceStatus(entry, row, undefined, undefined, false, NOW);
  for (const job of ['queued', 'leased', 'running']) {
    const row = { ...fresh, integration_jobs: [{ status: job, created_at: ago(2), updated_at: ago(1) }] };
    assert.equal(status(row), 'syncing');
    assert.equal(problemLine(account, row, null, 'UTC', NOW), undefined);
    const shown = toSource(account, row, 'UTC', false, NOW);
    assert.deepEqual([shown.status, shown.problem], ['syncing', null]);
  }
  // no read in the queue: consent was never finished (or the read could not be queued), so it still needs the person
  assert.equal(status({ ...fresh, integration_jobs: [] }), 'needsYou');
  assert.equal(status({ ...fresh, integration_jobs: [{ status: 'failed', created_at: ago(2) }] }), 'needsYou');
  // a read that already failed is not fresh
  const failed = { last_attempt_at: ago(3), last_success_at: null, last_error: 'x', consecutive_failures: 1 };
  assert.equal(status({ ...fresh, integration_sync_states: failed, integration_jobs: [{ status: 'queued', created_at: ago(2) }] }), 'needsYou');
  // expired and error are never softened by a queued read
  for (const stored of ['expired', 'error']) assert.equal(status({ ...fresh, status: stored, integration_jobs: [{ status: 'queued', created_at: ago(2) }] }), 'needsYou');
  // on-phone sources are unchanged: pending stays unknown
  assert.equal(status({ ...fresh, provider_id: phone.id, integration_jobs: [{ status: 'queued', created_at: ago(2) }] }, phone), 'unknown');
});

// Review of #410: "syncing" must not last for ever. The first read has 30 minutes from when it was queued.
test('B70: a fresh grant stops reading as syncing once its first read is 30 minutes old', () => {
  const NOW = Date.parse('2026-11-16T22:30:00.000Z');
  const ago = (ms: number) => new Date(NOW - ms).toISOString();
  const account = INTEGRATION_CATALOG.find((e) => e.collectionMode === 'oauth_api')!;
  const fresh = { id: 'c1', provider_id: account.id, status: 'action_required', disconnected_at: null, integration_sync_states: null, hasData: false };
  const status = (jobs: SourceConnection['integration_jobs']) => sourceStatus(account, { ...fresh, integration_jobs: jobs }, undefined, undefined, false, NOW);
  assert.equal(FRESH_GRANT_MAX_MS, 30 * 60_000);
  for (const job of ['queued', 'leased', 'running']) {
    assert.equal(status([{ status: job, created_at: ago(FRESH_GRANT_MAX_MS - 1000) }]), 'syncing', 'just inside the bound');
    assert.equal(status([{ status: job, created_at: ago(FRESH_GRANT_MAX_MS) }]), 'needsYou', 'at the bound');
    // a re-lease moves updated_at, never created_at: a stuck read cannot renew itself
    assert.equal(status([{ status: job, created_at: ago(2 * FRESH_GRANT_MAX_MS), updated_at: ago(1000) }]), 'needsYou');
  }
  // only updated_at to go on: it is the bound
  assert.equal(status([{ status: 'queued', updated_at: ago(60_000) }]), 'syncing');
  assert.equal(status([{ status: 'queued', created_at: null, updated_at: ago(FRESH_GRANT_MAX_MS + 1) }]), 'needsYou');
  // no readable time is never "syncing"
  for (const job of [{ status: 'queued' }, { status: 'queued', created_at: null, updated_at: null }, { status: 'queued', created_at: 'not a time' }]) assert.equal(status([job]), 'needsYou');
  // one old stuck read and one new one: the new one counts
  assert.equal(status([{ status: 'leased', created_at: ago(3 * FRESH_GRANT_MAX_MS) }, { status: 'queued', created_at: ago(5000) }]), 'syncing');
  const stale = { ...fresh, integration_jobs: [{ status: 'queued', created_at: ago(FRESH_GRANT_MAX_MS) }] };
  assert.equal(toSource(account, stale, 'UTC', false, NOW).problem, 'needs you to sign in again');
  // a connected source's ordinary reads are untouched by the bound
  assert.equal(sourceStatus(account, { ...fresh, status: 'connected', integration_jobs: [{ status: 'running' }] }, undefined, undefined, false, NOW), 'syncing');
});
