import assert from 'node:assert/strict';
import test from 'node:test';
import { asServiceRole, freshDatabase, insertUser } from './support/database.js';
import { pgliteRpc } from './support/pglite-rpc.js';
import { supabaseShareStore, type ShareDbClient } from '../src/shares/store.js';
import { checkShareUrl } from '../src/shares/url.js';
import { composeContent, ShareCreateBody } from '../src/shares/doors.js';

test('share URL syntax, normalization, limits and fragments', () => {
  for (const url of ['ftp://h', 'javascript:alert(1)', 'https://u:p@h', 'https://h:8443/', 'https://h/\u0000', 'https://h/' + 'x'.repeat(2039)]) {
    assert.equal(checkShareUrl(url), null);
  }
  assert.equal(checkShareUrl('HTTPS://Example.COM:443/a?b=1#c'), 'https://example.com/a?b=1#c');
  assert.equal(checkShareUrl('https://h:80/'), 'https://h:80/');
  assert.equal(checkShareUrl('http://h:443/'), 'http://h:443/');
  assert.ok(checkShareUrl('https://h/' + 'x'.repeat(2038)));
});

test('strict share body and words-before-URL composition', () => {
  const body = { clientEntryId: '5f0c2b1e-7a43-4c1d-9e2a-0b6d8f1a3c02', text: ' words ', goalChoice: 'none', sharedAt: '2026-10-21T13:05:00.000Z' };
  assert.equal(composeContent(ShareCreateBody.parse(body)), 'words');
  for (const patch of [
    { text: ' ', note: 'note only' }, { goalChoice: 'kept' }, { goalId: body.clientEntryId },
    { userId: body.clientEntryId }, { text: 'x'.repeat(20001) }, { note: 'x'.repeat(2001) },
    { sharedAt: '2026-10-21T13:05:00+00:00' }, { text: 'x\u0000' },
  ]) assert.equal(ShareCreateBody.safeParse({ ...body, ...patch }).success, false);
  assert.equal(composeContent({ note: ' for the trip planning ', text: 'the bit about naps', url: 'https://example.com/essays/on-sleep' }),
    'for the trip planning. the bit about naps https://example.com/essays/on-sleep');
  for (const note of ['why?', 'yes!', 'done.']) assert.equal(composeContent({ note, text: 'words' }), `${note} words`);
});

test('036: atomic metadata, stored replay, mismatch, rollback, service-only execution', async () => {
  const db = await freshDatabase();
  try {
    const userId = await insertUser(db);
    const rpc = pgliteRpc(db);
    const store = supabaseShareStore({ ...rpc } as unknown as ShareDbClient);
    const input = {
      userId, clientEntryId: '5f0c2b1e-7a43-4c1d-9e2a-0b6d8f1a3c02', text: 'a share',
      contentDateIso: '2026-10-21T13:05:00.000Z', requestHash: 'original', appVersion: '1.0 (42)',
      zone: 'UTC', nowIso: '2026-10-21T14:05:00.000Z', extra: { goal_choice: 'none' as const, url: 'https://example.com/' },
    };
    const first = await asServiceRole(db, () => store.create(input));
    assert.equal(first.outcome, 'created');
    assert.ok('entry' in first);
    assert.equal(first.entry.contentType, 'shared_link');
    assert.equal(first.entry.at, input.contentDateIso);
    const { rows } = await db.query<{ metadata: Record<string, unknown> }>('SELECT metadata FROM raw_content WHERE id = $1', [first.entry.id]);
    assert.deepEqual(rows[0]!.metadata, {
      client_entry_id: input.clientEntryId, request_hash: 'original', app_version: input.appVersion,
      goal_choice: 'none', url: input.extra.url,
    });
    const replay = await asServiceRole(db, () => store.create({ ...input, extra: { goal_choice: 'none', url: 'https://changed.example/' } }));
    assert.deepEqual(replay, { outcome: 'replayed', entry: first.entry });
    assert.deepEqual(await asServiceRole(db, () => store.create({ ...input, requestHash: 'changed' })), { outcome: 'mismatch' });
    assert.equal((await db.query('SELECT id FROM raw_content WHERE user_id = $1', [userId])).rows.length, 1);
    // A failure in the metadata UPDATE must roll the insert back with it.
    await db.exec(`CREATE FUNCTION reject_share_update() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'test rollback'; END $$;
      CREATE TRIGGER reject_share_update BEFORE UPDATE ON raw_content FOR EACH ROW EXECUTE FUNCTION reject_share_update();`);
    await assert.rejects(asServiceRole(db, () => store.create({ ...input, clientEntryId: '5f0c2b1e-7a43-4c1d-9e2a-0b6d8f1a3c03' })), /share_create failed/);
    assert.equal((await db.query('SELECT id FROM raw_content WHERE user_id = $1', [userId])).rows.length, 1);
    for (const role of ['anon', 'authenticated']) {
      await db.exec(`SET ROLE ${role}`);
      const denied = await rpc.rpc('share_create', {
        p_user: userId, p_client_entry_id: input.clientEntryId, p_content: input.text,
        p_content_date: input.contentDateIso, p_request_hash: input.requestHash,
        p_app_version: null, p_zone: null, p_now: input.nowIso, p_extra: {},
      });
      await db.exec('RESET ROLE');
      assert.equal(denied.error?.code, '42501');
    }
  } finally { await db.close(); }
});

test('goal lookup constrains id and caller in one select, ignores status, sanitizes errors', async () => {
  const calls: unknown[] = [];
  let fail = false;
  const store = supabaseShareStore({
    rpc: async () => ({ data: null, error: null }),
    from: (table) => { calls.push(table); return { select: (columns) => { calls.push(columns); return {
      eq: (column, value) => { calls.push([column, value]); return { eq: (ownerColumn, owner) => {
        calls.push([ownerColumn, owner]); return { maybeSingle: async () => ({ data: { id: value }, error: fail ? { code: 'test', message: 'SENTINEL' } : null }) };
      } }; },
    }; } }; },
  });
  assert.equal(await store.ownsGoal('caller', 'goal'), true);
  assert.deepEqual(calls, ['goals', 'id', ['id', 'goal'], ['user_id', 'caller']]);
  fail = true;
  await assert.rejects(store.ownsGoal('caller', 'goal'), { message: 'goals lookup failed (test)' });
});
