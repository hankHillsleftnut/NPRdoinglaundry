/**
 * BE.doorlist: the mounted `/v2` routes are the contract fixture exactly.
 * The list is read from the live Express app (src/doors/doorlist.ts), so a
 * door added, renamed or dropped in any mount fails here until
 * docs/team/contracts/fixtures/00/doors.json says so too.
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import express, { Router } from 'express';
import { captures, listV2Doors, listV2DoorsInMountOrder, type Door } from '../src/doors/doorlist.js';
import { startHarness } from './support/harness.js';

const FIXTURE = join(__dirname, '..', '..', 'docs', 'team', 'contracts', 'fixtures', '00', 'doors.json');
const fixture = () => (JSON.parse(readFileSync(FIXTURE, 'utf8')) as { doors: Door[] }).doors;

test('every mounted /v2 route is in the fixture, and nothing else is', async () => {
  const h = await startHarness();
  try {
    const live = listV2Doors(h.app);
    assert.deepEqual(live, fixture(), 'the router and docs/team/contracts/fixtures/00/doors.json differ: change both, as a contract change');
    assert.ok(live.some((d) => d.method === 'GET' && d.path === '/v2/sources'), 'the sources door is listed');
    assert.ok(live.some((d) => d.method === 'POST' && d.path === '/v2/sources/:id/connect'), 'the source connect door is listed');
    assert.ok(live.some((d) => d.method === 'GET' && d.path === '/v2/meta'), 'the public meta door is listed');
    assert.ok(live.some((d) => d.method === 'DELETE' && d.path === '/v2/account'), 'the account door is listed');
    assert.ok(live.some((d) => d.method === 'POST' && d.path === '/v2/auth/refresh'), 'the session doors are listed');
  } finally {
    await h.close();
  }
});

test('the fixture includes the account summary read door', () => {
  assert.ok(fixture().some((d) => d.method === 'GET' && d.path === '/v2/account'));
});

test('the fixture is sorted, each door once, every segment a template', () => {
  const doors = fixture();
  const keys = doors.map((d) => `${d.method} ${d.path}`);
  assert.equal(new Set(keys).size, keys.length, 'no door twice');
  const paths = doors.map((d) => d.path);
  assert.deepEqual(paths, [...paths].sort(), 'sorted by path');
  for (const door of doors) {
    assert.match(door.method, /^(GET|POST|PUT|PATCH|DELETE)$/, door.path);
    assert.match(door.path, /^\/v2\//, door.path);
    for (const segment of door.path.split('/').slice(2)) assert.match(segment, /^(:[a-z][A-Za-z]*|[a-z][a-z-]*)$/, door.path);
  }
});

test('a door the router gains is caught: the live list stops matching the fixture', async () => {
  const h = await startHarness();
  try {
    assert.deepEqual(listV2Doors(h.app), fixture());
    h.app.get('/v2/not-in-the-fixture', (_req, res) => res.end());
    assert.notDeepEqual(listV2Doors(h.app), fixture(), 'a new route must show up');
    assert.ok(listV2Doors(h.app).some((d) => d.method === 'GET' && d.path === '/v2/not-in-the-fixture'));
  } finally {
    await h.close();
  }
});

test('the walker reads nested mounts, every method, and leaves plain middleware and non-/v2 routes out', () => {
  const app = express();
  const inner = Router();
  inner.get('/things/:id', (_req, res) => res.end());
  inner.delete('/things/:id', (_req, res) => res.end());
  inner.use((_req, res) => res.status(404).end()); // a fall-through, not a door
  const outer = Router();
  outer.use('/deep', inner);
  outer.post('/', (_req, res) => res.end()); // the mount point itself
  app.use(express.json()); // middleware without a path
  app.use('/v2/meta', (_req, res) => res.end()); // middleware on a path, not a route: not a door
  app.use('/v2', outer);
  app.get('/health', (_req, res) => res.end());
  app.put('/v2/top', (_req, res) => res.end());
  assert.deepEqual(listV2Doors(app), [
    { method: 'POST', path: '/v2' },
    { method: 'GET', path: '/v2/deep/things/:id' },
    { method: 'DELETE', path: '/v2/deep/things/:id' },
    { method: 'PUT', path: '/v2/top' },
  ]);
});

test('a mount with a parameter is refused, never guessed', () => {
  const app = express();
  const inner = Router();
  inner.get('/x', (_req, res) => res.end());
  app.use('/v2/:tenant', inner);
  assert.throws(() => listV2Doors(app), /mount with parameters/);
});

test('no door is shadowed by an earlier :param door of the same method', async () => {
  assert.ok(captures('/v2/entries/:id', '/v2/entries/today'));
  assert.ok(!captures('/v2/entries/:id', '/v2/entries/today/x'));
  assert.ok(!captures('/v2/entries/:id', '/v2/entries/:other'));
  const h = await startHarness();
  try {
    const doors = listV2DoorsInMountOrder(h.app);
    assert.deepEqual([...doors].sort((a, b) => (a.path < b.path ? -1 : a.path > b.path ? 1 : 0)).map((d) => d.path), listV2Doors(h.app).map((d) => d.path), 'the same doors, in mount order');
    doors.forEach((later, j) =>
      doors.slice(0, j).forEach((earlier) => {
        if (earlier.method === later.method && earlier.path !== later.path) {
          assert.ok(!captures(earlier.path, later.path), `${earlier.method} ${earlier.path} is mounted before ${later.path} and swallows it`);
        }
      }),
    );
  } finally {
    await h.close();
  }
});

test('an array path is every door it names; a sub-app, a regexp path or an unnamed method is refused', () => {
  const app = express();
  app.get(['/v2/one', '/v2/two'], (_req, res) => res.end());
  assert.deepEqual(listV2Doors(app), [
    { method: 'GET', path: '/v2/one' },
    { method: 'GET', path: '/v2/two' },
  ]);
  const sub = express();
  sub.use('/v2/beta', express());
  assert.throws(() => listV2Doors(sub), /sub-app mounted/);
  const legacy = express();
  legacy.use('/beta', express()); // not under /v2: not the list's business
  legacy.all('/old', (_req, res) => res.end());
  assert.deepEqual(listV2Doors(legacy), []);
  const all = express();
  all.all('/v2/anything', (_req, res) => res.end());
  assert.throws(() => listV2Doors(all), /methods the list can't name/);
  const rx = express();
  rx.get(/^\/v2\/rx$/, (_req, res) => res.end());
  assert.throws(() => listV2Doors(rx), /can't name|unexpected mount/);
});
