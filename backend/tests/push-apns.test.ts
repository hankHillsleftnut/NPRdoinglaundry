/**
 * Change 52 (F157): the APNs client. Token auth (.p8, ES256) over HTTP/2,
 * against a real local HTTP/2 server; no network, no real key (one is made
 * for the test). It stays off unless every setting is present.
 */
import assert from 'node:assert/strict';
import { generateKeyPairSync, verify } from 'node:crypto';
import { connect as h2connect, constants as h2, createServer, type Http2Server, type IncomingHttpHeaders, type ServerHttp2Stream } from 'node:http2';
import type { AddressInfo } from 'node:net';
import test, { after, before } from 'node:test';
import { APNS_HOSTS, apnsSettingsFrom, classify, createApnsClient, liveActivityPayload, notProcessedByGoaway, providerToken, pushSendEnabled, topicFor, type ApnsSettings } from '../src/push/apns.js';

const { privateKey, publicKey } = generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
const pem = (privateKey.export({ type: 'pkcs8', format: 'pem' }) as string).trim();
const settings: ApnsSettings = { key: pem, keyId: 'ABC123DEFG', teamId: 'TEAM123456', topic: 'com.example.app' };

const b64 = (s: string) => JSON.parse(Buffer.from(s, 'base64url').toString('utf8')) as Record<string, unknown>;

test('off unless the key, key id, team id and topic are all set; the key is read as PEM, escaped PEM or base64', () => {
  const env = { APNS_KEY: pem, APNS_KEY_ID: 'ABC123DEFG', APNS_TEAM_ID: 'TEAM123456', APNS_TOPIC: 'com.example.app' };
  assert.deepEqual(apnsSettingsFrom(env), settings);
  for (const missing of Object.keys(env)) assert.equal(apnsSettingsFrom({ ...env, [missing]: '' }), null, missing);
  assert.equal(apnsSettingsFrom({}), null);
  // M4: the kill switch fails safe. On only when unset or plainly on; anything else is off.
  for (const off of ['false', 'FALSE', 'False', '0', 'off', 'OFF', 'no', 'No', '', ' ', 'flase', 'disabled']) {
    assert.equal(apnsSettingsFrom({ ...env, PUSH_SEND_ENABLED: off }), null, JSON.stringify(off));
    assert.equal(pushSendEnabled(off), false);
  }
  for (const on of ['true', 'TRUE', '1', 'on', 'yes', ' true ']) assert.ok(apnsSettingsFrom({ ...env, PUSH_SEND_ENABLED: on }), on);
  assert.ok(pushSendEnabled(undefined));
  // L3: only the key Apple accepts (EC, P-256). An RSA key or another curve would be refused every minute.
  const rsa = generateKeyPairSync('rsa', { modulusLength: 2048 }).privateKey.export({ type: 'pkcs8', format: 'pem' }) as string;
  const p384 = generateKeyPairSync('ec', { namedCurve: 'secp384r1' }).privateKey.export({ type: 'pkcs8', format: 'pem' }) as string;
  assert.equal(apnsSettingsFrom({ ...env, APNS_KEY: rsa }), null);
  assert.equal(apnsSettingsFrom({ ...env, APNS_KEY: p384 }), null);
  assert.equal(apnsSettingsFrom({ ...env, APNS_KEY: pem.replace(/\n/g, '\\n') })!.key.trim(), pem.trim());
  assert.equal(apnsSettingsFrom({ ...env, APNS_KEY: Buffer.from(pem).toString('base64') })!.key.trim(), pem.trim());
  assert.equal(apnsSettingsFrom({ ...env, APNS_KEY: 'not a key' }), null);
});

test('the provider token is an ES256 JWT with kid, iss and iat that Apple could verify', () => {
  const token = providerToken(settings, 1_800_000_000);
  const [h, c, sig] = token.split('.') as [string, string, string];
  assert.deepEqual(b64(h), { alg: 'ES256', kid: 'ABC123DEFG' });
  assert.deepEqual(b64(c), { iss: 'TEAM123456', iat: 1_800_000_000 });
  assert.ok(verify('sha256', Buffer.from(`${h}.${c}`), { key: publicKey, dsaEncoding: 'ieee-p1363' }, Buffer.from(sig, 'base64url')));
});

test('what each answer from Apple means for the token', () => {
  assert.equal(classify(200, null), 'sent');
  assert.equal(classify(410, 'Unregistered'), 'remove');
  assert.equal(classify(410, 'ExpiredToken'), 'remove');
  assert.equal(classify(400, 'BadDeviceToken'), 'remove');
  // our mistake, not the phone's: never delete a token for these
  for (const reason of ['DeviceTokenNotForTopic', 'TopicDisallowed', 'BadTopic', 'MissingTopic', 'BadCollapseId', 'PayloadEmpty']) assert.equal(classify(400, reason), 'config', reason);
  for (const reason of ['ExpiredProviderToken', 'InvalidProviderToken', 'MissingProviderToken', 'BadCertificate']) assert.equal(classify(403, reason), 'auth', reason);
  assert.equal(classify(413, 'PayloadTooLarge'), 'config');
  assert.equal(classify(429, 'TooManyRequests'), 'retry');
  assert.equal(classify(429, 'TooManyProviderTokenUpdates'), 'retry');
  assert.equal(classify(500, 'InternalServerError'), 'retry');
  assert.equal(classify(503, 'ServiceUnavailable'), 'retry');
  assert.equal(classify(418, 'SomethingNew'), 'retry');
});

test('sandbox tokens go to the sandbox host, production tokens to production', () => {
  assert.deepEqual(APNS_HOSTS, { sandbox: 'https://api.sandbox.push.apple.com', production: 'https://api.push.apple.com' });
});

// ---- over a real HTTP/2 connection ----
let server: Http2Server;
let origin = '';
const seen: Array<{ path: string; headers: IncomingHttpHeaders; body: string }> = [];
let reply: (path: string) => { status: number; body?: string } = () => ({ status: 200 });

before(async () => {
  server = createServer();
  server.on('stream', (stream, headers) => {
    const chunks: Buffer[] = [];
    stream.on('data', (c: Buffer) => chunks.push(c));
    stream.on('end', () => {
      const path = String(headers[':path']);
      seen.push({ path, headers, body: Buffer.concat(chunks).toString('utf8') });
      const r = reply(path);
      stream.respond({ ':status': r.status, 'apns-id': 'test' });
      stream.end(r.body ?? '');
    });
  });
  await new Promise<void>((r) => server.listen(0, '127.0.0.1', () => r()));
  origin = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
});
after(() => { server.close(); });

const TOKEN = 'a'.repeat(64);
const note = { payload: { aps: { alert: { title: 't', body: 'b' } } }, expiresAt: 1_800_003_600_000, collapseId: 'episodeReady-2026-11-14' };

test('a send is one POST with the headers Apple needs, and the token is reused for 50 minutes', async () => {
  seen.length = 0;
  reply = () => ({ status: 200 });
  let now = 1_800_000_000_000;
  const client = createApnsClient(settings, { now: () => now, hosts: { sandbox: origin, production: origin } });
  try {
    assert.deepEqual(await client.send({ token: TOKEN, environment: 'sandbox' }, note), { outcome: 'sent', status: 200, reason: null });
    const first = seen[0]!;
    assert.equal(first.path, `/3/device/${TOKEN}`);
    assert.equal(first.headers[':method'], 'POST');
    assert.equal(first.headers['apns-topic'], 'com.example.app');
    assert.equal(first.headers['apns-push-type'], 'alert');
    assert.equal(first.headers['apns-priority'], '10');
    assert.equal(first.headers['apns-expiration'], '1800003600');
    assert.equal(first.headers['apns-collapse-id'], 'episodeReady-2026-11-14');
    assert.match(String(first.headers.authorization), /^bearer [\w-]+\.[\w-]+\.[\w-]+$/);
    assert.deepEqual(JSON.parse(first.body), note.payload);

    now += 49 * 60_000;
    await client.send({ token: TOKEN, environment: 'production' }, note);
    assert.equal(seen[1]!.headers.authorization, first.headers.authorization, 'same token inside 50 minutes');
    now += 2 * 60_000;
    await client.send({ token: TOKEN, environment: 'production' }, note);
    assert.notEqual(seen[2]!.headers.authorization, first.headers.authorization, 'a new token after 50 minutes');
  } finally { client.close(); }
});

test('Apple\'s refusals come back as what to do, and a dead connection is a retry, never a throw', async () => {
  const client = createApnsClient(settings, { now: () => 1_800_000_000_000, hosts: { sandbox: origin, production: 'http://127.0.0.1:1' } });
  try {
    reply = () => ({ status: 410, body: JSON.stringify({ reason: 'Unregistered', timestamp: 1 }) });
    assert.deepEqual(await client.send({ token: TOKEN, environment: 'sandbox' }, note), { outcome: 'remove', status: 410, reason: 'Unregistered' });
    reply = () => ({ status: 400, body: JSON.stringify({ reason: 'DeviceTokenNotForTopic' }) });
    assert.deepEqual(await client.send({ token: TOKEN, environment: 'sandbox' }, note), { outcome: 'config', status: 400, reason: 'DeviceTokenNotForTopic' });
    reply = () => ({ status: 400, body: 'not json' });
    assert.deepEqual(await client.send({ token: TOKEN, environment: 'sandbox' }, note), { outcome: 'config', status: 400, reason: null });
    assert.deepEqual(await client.send({ token: TOKEN, environment: 'production' }, note), { outcome: 'retry', status: 0, reason: 'connection' });
  } finally { client.close(); }
});

test('a collapse id over 64 bytes or a payload over 4 KB is refused here, before Apple sees it', async () => {
  const client = createApnsClient(settings, { now: () => 1, hosts: { sandbox: origin, production: origin } });
  try {
    seen.length = 0;
    assert.equal((await client.send({ token: TOKEN, environment: 'sandbox' }, { ...note, collapseId: 'x'.repeat(65) })).outcome, 'config');
    assert.equal((await client.send({ token: TOKEN, environment: 'sandbox' }, { ...note, payload: { aps: { alert: { title: 't', body: 'b'.repeat(4100) } } } })).outcome, 'config');
    assert.equal(seen.length, 0);
  } finally { client.close(); }
});

test('a Live Activity push uses its own push type and topic, and can go at priority 5 (F164)', async () => {
  assert.equal(topicFor('com.example.app', 'alert'), 'com.example.app');
  assert.equal(topicFor('com.example.app', 'liveactivity'), 'com.example.app.push-type.liveactivity');
  seen.length = 0;
  reply = () => ({ status: 200 });
  const now = 1_800_000_000_000;
  const client = createApnsClient(settings, { now: () => now, hosts: { sandbox: origin, production: origin } });
  try {
    const start = liveActivityPayload({ event: 'start', attributesType: 'WeekHookAttributes', attributes: { episodeId: 'e1' }, contentState: { line: 'x' }, alert: { title: 't', body: 'b' }, staleAt: now + 3600_000 }, now);
    assert.deepEqual(start, { aps: { timestamp: 1_800_000_000, event: 'start', 'attributes-type': 'WeekHookAttributes', attributes: { episodeId: 'e1' }, 'content-state': { line: 'x' }, alert: { title: 't', body: 'b' }, 'stale-date': 1_800_003_600 } });
    assert.deepEqual(liveActivityPayload({ event: 'update', contentState: { line: 'y' } }, now), { aps: { timestamp: 1_800_000_000, event: 'update', 'content-state': { line: 'y' } } });
    assert.deepEqual(liveActivityPayload({ event: 'end', dismissAt: now + 60_000 }, now), { aps: { timestamp: 1_800_000_000, event: 'end', 'dismissal-date': 1_800_000_060 } });
    const r = await client.send({ token: TOKEN, environment: 'production' }, { pushType: 'liveactivity', priority: 5, payload: start, expiresAt: now + 3600_000 });
    assert.equal(r.outcome, 'sent');
    assert.equal(seen[0]!.headers['apns-push-type'], 'liveactivity');
    assert.equal(seen[0]!.headers['apns-topic'], 'com.example.app.push-type.liveactivity');
    assert.equal(seen[0]!.headers['apns-priority'], '5');
    assert.deepEqual(JSON.parse(seen[0]!.body), start);
  } finally { client.close(); }
});

test('M1: silence after the request left is "unknown", never "retry"; a connection that was never made is "retry"', async () => {
  // a server that takes the request and never answers
  const silent = createServer();
  silent.on('stream', () => { /* never responds */ });
  await new Promise<void>((r) => silent.listen(0, '127.0.0.1', () => r()));
  const silentOrigin = `http://127.0.0.1:${(silent.address() as AddressInfo).port}`;
  const client = createApnsClient(settings, { now: () => 1_800_000_000_000, hosts: { sandbox: silentOrigin, production: 'http://127.0.0.1:1' }, timeoutMs: 150 });
  try {
    assert.deepEqual(await client.send({ token: TOKEN, environment: 'sandbox' }, note), { outcome: 'unknown', status: 0, reason: 'no answer' });
    assert.deepEqual(await client.send({ token: TOKEN, environment: 'production' }, note), { outcome: 'retry', status: 0, reason: 'connection' });
    assert.equal(classify(0, null), 'retry', 'classify never invents "unknown": only the client knows the request left');
  } finally {
    client.close();
    silent.close();
  }
});

test('L4: many failed sends on one connection leave no listeners behind', async () => {
  reply = () => ({ status: 503, body: JSON.stringify({ reason: 'ServiceUnavailable' }) });
  const warnings: string[] = [];
  const onWarning = (w: Error) => warnings.push(w.name);
  process.on('warning', onWarning);
  const client = createApnsClient(settings, { now: () => 1_800_000_000_000, hosts: { sandbox: origin, production: origin } });
  try {
    for (let i = 0; i < 25; i++) assert.equal((await client.send({ token: TOKEN, environment: 'sandbox' }, note)).outcome, 'retry');
    await new Promise((r) => setImmediate(r));
    assert.deepEqual(warnings.filter((w) => w === 'MaxListenersExceededWarning'), []);
  } finally {
    client.close();
    process.off('warning', onWarning);
  }
});

// ---- review 2, N2 ----
async function fake(onStream: (stream: ServerHttp2Stream, n: number) => void): Promise<{ origin: string; connections: () => number; close: () => void }> {
  const srv = createServer();
  let n = 0, connections = 0;
  srv.on('session', () => { connections++; });
  srv.on('stream', (stream) => { stream.on('error', () => {}); onStream(stream, ++n); });
  await new Promise<void>((r) => srv.listen(0, '127.0.0.1', () => r()));
  return { origin: `http://127.0.0.1:${(srv.address() as AddressInfo).port}`, connections: () => connections, close: () => srv.close() };
}

test('N2: a refused stream is "retry" (HTTP/2 says it was not processed), never "unknown"; so is a GOAWAY that stops before our request', async () => {
  const refusing = await fake((stream) => stream.close(h2.NGHTTP2_REFUSED_STREAM));
  const client = createApnsClient(settings, { now: () => 1_800_000_000_000, hosts: { sandbox: refusing.origin, production: refusing.origin }, timeoutMs: 400 });
  try {
    assert.deepEqual(await client.send({ token: TOKEN, environment: 'sandbox' }, note), { outcome: 'retry', status: 0, reason: 'refused' });
  } finally {
    client.close();
    refusing.close();
  }
  // Node's own HTTP/2 server always names the newest stream in its GOAWAY, so the "stopped before ours" case
  // cannot be played here; the rule itself is one line and is held on its own.
  assert.equal(notProcessedByGoaway(3, 1), true, 'our stream came after the last one the server took');
  assert.equal(notProcessedByGoaway(1, 0), true);
  assert.equal(notProcessedByGoaway(1, 1), false, 'the server may have acted on ours: not safe to resend');
  assert.equal(notProcessedByGoaway(1, 5), false);
  assert.equal(notProcessedByGoaway(undefined, 0), false);
});

test('N2: when Apple\'s status arrived, that is the answer, even if the rest of the reply never does', async () => {
  const half = await fake((stream) => { stream.respond({ ':status': 200 }); /* and never ends */ });
  const client = createApnsClient(settings, { now: () => 1_800_000_000_000, hosts: { sandbox: half.origin, production: half.origin }, timeoutMs: 200 });
  try {
    assert.deepEqual(await client.send({ token: TOKEN, environment: 'sandbox' }, note), { outcome: 'sent', status: 200, reason: null });
  } finally {
    client.close();
    half.close();
  }
});

test('N2: a connection that has sat idle for a minute is not reused: the next send connects afresh', async () => {
  const srv = await fake((stream) => { stream.respond({ ':status': 200 }); stream.end(); });
  let now = 1_800_000_000_000;
  const client = createApnsClient(settings, { now: () => now, hosts: { sandbox: srv.origin, production: srv.origin } });
  try {
    await client.send({ token: TOKEN, environment: 'sandbox' }, note);
    now += 30_000;
    await client.send({ token: TOKEN, environment: 'sandbox' }, note);
    assert.equal(srv.connections(), 1, 'reused inside a minute');
    now += 61_000;
    assert.equal((await client.send({ token: TOKEN, environment: 'sandbox' }, note)).outcome, 'sent');
    assert.equal(srv.connections(), 2, 'a fresh connection after a minute idle');
  } finally {
    client.close();
    srv.close();
  }
});

test('T1: a connection that comes up after the timeout carries no request: "retry" means nothing reached Apple, so the retry is the only one', async () => {
  let seenByServer = 0;
  const srv = await fake((stream) => { seenByServer++; stream.respond({ ':status': 200 }); stream.end(); });
  const port = Number(new URL(srv.origin).port);
  let slow = true;
  const client = createApnsClient(settings, {
    now: () => 1_800_000_000_000,
    hosts: { sandbox: srv.origin, production: srv.origin },
    timeoutMs: 200,
    // The first connection takes 700 ms to come up (here: a slow name lookup); later ones are quick.
    connect: (origin) => {
      if (!slow) return h2connect(origin);
      slow = false;
      type Done = (err: Error | null, address: string | Array<{ address: string; family: number }>, family?: number) => void;
      const lookup = (_host: string, options: { all?: boolean }, done: Done) => {
        setTimeout(() => (options.all ? done(null, [{ address: '127.0.0.1', family: 4 }]) : done(null, '127.0.0.1', 4)), 700);
      };
      return h2connect(`http://slow.test:${port}`, { lookup } as unknown as Parameters<typeof h2connect>[1]);
    },
  });
  try {
    assert.deepEqual(await client.send({ token: TOKEN, environment: 'sandbox' }, note), { outcome: 'retry', status: 0, reason: 'connection' });
    // long enough for the slow connection to have come up and written anything it still held
    await new Promise((r) => setTimeout(r, 1200));
    assert.equal(seenByServer, 0, 'the timed-out request never reaches the server');
    assert.equal((await client.send({ token: TOKEN, environment: 'sandbox' }, note)).outcome, 'sent');
    assert.equal(seenByServer, 1, 'the retry is the one and only request');
  } finally {
    client.close();
    srv.close();
  }
});
