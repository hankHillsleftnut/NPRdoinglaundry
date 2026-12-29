import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { doorSuite } from './support/door-suite.js';
import { startHarness } from './support/harness.js';
import type { UsageRow } from '../src/usage/events.js';

/** Contract 00 §5b: what the app did, so we can see where people stop. */
const fixture = (name: string) =>
  JSON.parse(readFileSync(fileURLToPath(new URL(`../../docs/team/contracts/fixtures/00/${name}`, import.meta.url)), 'utf8'));
const BODY = fixture('events.request.json') as { sessionId: string; events: Record<string, unknown>[] };
const NOW = Date.parse('2026-10-22T09:31:00.000Z');
const ME = '11111111-1111-4111-8111-111111111111';

const keeper = () => {
  const rows: UsageRow[] = [];
  return { rows, record: (row: UsageRow) => { rows.push(row); } };
};

doorSuite({
  method: 'POST', path: '/v2/events', bucket: 'write', openToWaitlisted: true, now: NOW,
  validBody: BODY,
  invalid: { body: { ...BODY, events: [] } },
  stores: () => ({ usage: keeper() }),
  expect: () => fixture('events.response.json').data,
});

async function send(body: unknown, usage: ReturnType<typeof keeper> | null) {
  const h = await startHarness({ now: NOW, ...(usage ? { usage } : {}) });
  try {
    const res = await fetch(`${h.url}/v2/events`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${h.asUser(ME)}`, 'Content-Type': 'application/json', 'X-App-Version': '1.0 (42)' },
      body: JSON.stringify(body),
    });
    return { status: res.status, body: await res.json() as { data?: { keeping: boolean } } };
  } finally {
    await h.close();
  }
}

test('events are kept under the token\'s person, with the session and the app version', async () => {
  const usage = keeper();
  assert.equal((await send(BODY, usage)).status, 200);
  assert.deepEqual(usage.rows.map((r) => [r.kind, r.name, r.properties]), [
    ['track', 'app_launch', {}],
    ['screen', 'screen_shown', { screen: 'first_run' }],
    ['track', 'control_tapped', { screen: 'first_run', control: 'first_run.send' }],
  ]);
  for (const row of usage.rows) {
    assert.equal(row.user_id, ME);
    assert.equal(row.source, 'app');
    assert.equal(row.session_id, BODY.sessionId);
    assert.equal(row.app_version, '1.0 (42)');
  }
});

test('nothing a person wrote can get in: unknown fields and names off the lists are refused, and nothing is kept', async () => {
  const usage = keeper();
  const with1 = (event: Record<string, unknown>) => ({ ...BODY, events: [{ ...BODY.events[1], ...event }] });
  for (const bad of [
    with1({ text: 'my divorce' }), with1({ screen: 'my_divorce' }), with1({ control: 'call mom' }), with1({ kind: 'custom' }),
    { ...BODY, userId: '22222222-2222-4222-8222-222222222222' }, { ...BODY, events: Array(101).fill(BODY.events[0]) },
  ]) assert.equal((await send(bad, usage)).status, 400);
  assert.deepEqual(usage.rows, []);
});

test('a wrong clock or a week-old event is left out, not an error', async () => {
  const usage = keeper();
  const at = (ms: number) => ({ t: new Date(NOW + ms).toISOString(), kind: 'app_launch' });
  const res = await send({ ...BODY, events: [at(-8 * 86_400_000), at(-1000), at(60_000), at(3_600_000)] }, usage);
  assert.equal(res.status, 200);
  assert.equal(usage.rows.length, 2);
});

test('with usage events off the door says so, and keeps nothing', async () => {
  const res = await send(BODY, null);
  assert.equal(res.status, 200);
  assert.deepEqual(res.body.data, { keeping: false });
});
