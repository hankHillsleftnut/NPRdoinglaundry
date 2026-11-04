import assert from 'node:assert/strict';
import { test } from 'node:test';
import { main, runAudioCheck } from './audio-check.mjs';

const base = 'https://api.example.test';
const token = 'fake-private-access-token';
const signed = 'https://audio.example.test/private.mp3?token=fake-signature';
const title = 'fake private episode title';
const episodeId = 'fake-private-episode-id';
const firstId = 'fake-private-first-id';
const envelope = data => Response.json({ success: true, data });

function fixture(options = {}) {
  const requests = [];
  let episodeReads = 0;
  const summary = (id, kind, createdAt) => ({ id, kind, createdAt, title, hasAudio: true });
  const audio = { url: signed, expiresAt: new Date(Date.now() + 3600000).toISOString() };
  const fetchImpl = async (input, init = {}) => {
    const url = new URL(input);
    requests.push({ url, headers: new Headers(init.headers), redirect: init.redirect });
    if (options.network) throw new Error(`${token} ${signed} ${title} ${episodeId} ${firstId}`);
    if (url.origin !== base) {
      assert.equal(new Headers(init.headers).get('authorization'), null);
      assert.equal(new Headers(init.headers).get('range'), 'bytes=0-1023');
      if (url.searchParams.get('token') !== 'fake-signature') {
        return new Response('private error body', { status: options.tamperedStatus ?? 403 });
      }
      return new Response(options.emptyAudio ? '' : new Uint8Array([1, 2, 3]), {
        status: options.audioStatus ?? 206,
        headers: { 'content-type': options.contentType ?? 'audio/mpeg' },
      });
    }
    assert.equal(new Headers(init.headers).get('authorization'), `Bearer ${token}`);
    if (url.pathname === '/v2/podcasts') {
      if (options.libraryStatus) return new Response(title, { status: options.libraryStatus });
      return envelope({
        hero: options.noHero ? null : summary(episodeId, 'weekly', '2026-11-02T00:00:00Z'),
        items: [
          { kind: 'brief', brief: { id: 'ignored-brief' } },
          ...(options.noFirst ? [] : [{ kind: 'episode', episode: summary(firstId, 'first', '2026-10-01T00:00:00Z') }]),
        ],
        nextCursor: null,
      });
    }
    if (url.pathname.startsWith('/v2/episodes/')) {
      episodeReads += 1;
      if (options.episodeStatus) return new Response(title, { status: options.episodeStatus });
      return envelope({ episode: { audio: {
        ...audio,
        ...(options.staleRenew && episodeReads > 2 ? { expiresAt: '2000-01-01T00:00:00Z' } : {}),
      } } });
    }
    if (url.pathname === '/v2/briefs/latest') {
      return envelope({ brief: options.noBrief ? null : options.noBriefAudio ? {} : { audio } });
    }
    throw new Error(`unexpected fixture request ${url}`);
  };
  return { fetchImpl, requests };
}

async function check(options) {
  const fake = fixture(options);
  return { result: await runAudioCheck({ base, token, fetchImpl: fake.fetchImpl }), ...fake };
}

test('happy path checks all five steps, renews the episode, and isolates bearer credentials', async () => {
  const { result, requests } = await check();
  assert.equal(result.ok, true);
  assert.deepEqual(result.steps.map(step => step.name), ['episode', 'tease', 'brief', 'expired', 'renew']);
  assert.ok(result.steps.every(step => step.ok));
  assert.deepEqual(result.steps.map(step => step.status), [206, 206, 206, 403, 200]);
  assert.equal(result.steps[0].bytes, 3);
  assert.equal(requests.filter(r => r.url.pathname === `/v2/episodes/${episodeId}`).length, 2);
  assert.ok(requests.every(r => r.redirect === 'error'));
});

test('HTML masquerading as successful audio fails the episode', async () => {
  const { result } = await check({ audioStatus: 200, contentType: 'text/html' });
  assert.equal(result.steps[0].ok, false);
  assert.equal(result.ok, false);
});

test('a tampered link that still plays fails expired', async () => {
  const { result } = await check({ tamperedStatus: 200 });
  assert.equal(result.steps.find(step => step.name === 'expired').ok, false);
  assert.equal(result.ok, false);
});

test('absent first episode and absent brief audio are successful skips', async () => {
  for (const options of [{ noBrief: true }, { noBriefAudio: true }]) {
    const { result } = await check({ ...options, noFirst: true });
    assert.equal(result.ok, true);
    assert.deepEqual(result.steps.filter(step => step.status === 'skipped').map(step => step.name), ['tease', 'brief']);
  }
});

test('episode HTTP failure returns a failed step without throwing', async () => {
  const { result } = await check({ episodeStatus: 500 });
  assert.equal(result.steps[0].ok, false);
  assert.equal(result.steps[0].status, 500);
  assert.equal(result.ok, false);
});

test('results and CLI logs never expose fixture secrets or response content', async () => {
  const messages = [];
  for (const options of [{}, { network: true }, { episodeStatus: 500 }]) {
    const fake = fixture(options);
    const result = await runAudioCheck({ base, token, fetchImpl: fake.fetchImpl });
    messages.push(JSON.stringify(result));
    const code = await main({ AUDIO_CHECK_BASE: base, AUDIO_CHECK_TOKEN: token }, {
      fetchImpl: fixture(options).fetchImpl,
      log: message => messages.push(message),
    });
    assert.equal(code, options.network || options.episodeStatus ? 1 : 0);
  }
  for (const secret of [token, signed, title, episodeId, firstId, 'private error body']) {
    assert.ok(!messages.join('\n').includes(secret));
  }
});

test('missing environment variables return CLI usage exit code 2', async () => {
  for (const env of [{}, { AUDIO_CHECK_BASE: base }, { AUDIO_CHECK_TOKEN: token }]) {
    assert.equal(await main(env, { log: () => {} }), 2);
  }
});

test('empty audio and expired renewal fail', async () => {
  assert.equal((await check({ emptyAudio: true })).result.steps[0].ok, false);
  assert.equal((await check({ staleRenew: true })).result.steps[4].ok, false);
});

test('library failures do not turn tease into an optional skip', async () => {
  const { result } = await check({ libraryStatus: 500 });
  assert.equal(result.ok, false);
  assert.equal(result.steps[1].ok, false);
});

test('an audio episode in items is used when hero is absent', async () => {
  const { result, requests } = await check({ noHero: true });
  assert.equal(result.ok, true);
  assert.equal(requests.find(r => r.url.pathname.startsWith('/v2/episodes/')).url.pathname, `/v2/episodes/${firstId}`);
});
