/**
 * Production audio check (Node 20, no packages).
 * Supply AUDIO_CHECK_BASE (backend origin) and AUDIO_CHECK_TOKEN (test account
 * access token) through your environment, then run:
 *   node scripts/audio-check/audio-check.mjs
 * Credentials are accepted only through these environment variables, never
 * flags or files. Output contains only step names, outcomes, statuses and bytes.
 * Lock-screen and Control Center playback remain a manual phone walk step.
 */
import { pathToFileURL } from 'node:url';

export async function runAudioCheck({ base, token, fetchImpl = fetch }) {
  const steps = [];
  let episodes;
  let selected;
  let signedLink;

  async function step(name, action) {
    const result = { name, ok: false, status: 'failed', bytes: 0 };
    try {
      await action(result);
    } catch {
      // Exceptions can contain URLs, credentials or response content.
      result.ok = false;
      result.status = 'network';
    }
    steps.push(result);
  }

  async function request(url, headers, result) {
    const response = await fetchImpl(url, {
      method: 'GET', headers, redirect: 'error', signal: AbortSignal.timeout(30000),
    });
    result.status = response.status;
    return response;
  }

  async function api(path, result) {
    const origin = new URL(base);
    if (!['https:', 'http:'].includes(origin.protocol) || origin.username || origin.password) return;
    const response = await request(new URL(path, origin.origin), { Authorization: `Bearer ${token}` }, result);
    if (!response.ok) {
      await response.body?.cancel();
      return;
    }
    const envelope = await response.json();
    return envelope.success === true ? envelope.data : undefined;
  }

  async function play(audio, result) {
    if (!audio?.url) return;
    signedLink ??= audio.url;
    const response = await request(audio.url, { Range: 'bytes=0-1023' }, result);
    const valid = [200, 206].includes(response.status)
      && /^audio\//i.test(response.headers.get('content-type') ?? '');
    if (!valid) {
      await response.body?.cancel();
      return;
    }
    const reader = response.body?.getReader();
    if (!reader) return;
    try {
      // A server may ignore Range. Stop after the first nonempty chunk rather
      // than downloading a whole episode just to prove it has bytes.
      while (result.bytes === 0) {
        const { done, value } = await reader.read();
        if (done) break;
        result.bytes += value.byteLength;
      }
    } finally {
      await reader.cancel();
    }
    result.ok = result.bytes > 0;
  }

  await step('episode', async result => {
    const library = await api('/v2/podcasts', result);
    if (!library || !Array.isArray(library.items)) return;
    episodes = [library.hero, ...library.items.filter(item => item.kind === 'episode').map(item => item.episode)]
      .filter(Boolean);
    selected = episodes.filter(episode => episode.hasAudio)
      .sort((a, b) => Date.parse(b.createdAt) - Date.parse(a.createdAt))[0];
    if (!selected) return;
    const data = await api(`/v2/episodes/${encodeURIComponent(selected.id)}`, result);
    await play(data?.episode?.audio, result);
  });

  await step('tease', async result => {
    if (!episodes) return;
    const first = episodes.find(episode => episode.kind === 'first');
    if (!first) {
      result.ok = true;
      result.status = 'skipped';
      return;
    }
    const data = await api(`/v2/episodes/${encodeURIComponent(first.id)}`, result);
    await play(data?.episode?.audio, result);
  });

  await step('brief', async result => {
    const data = await api('/v2/briefs/latest', result);
    if (!data || !Object.hasOwn(data, 'brief')) return;
    if (!data.brief?.audio) {
      result.ok = true;
      result.status = 'skipped';
      return;
    }
    await play(data.brief.audio, result);
  });

  await step('expired', async result => {
    if (!signedLink) return;
    const tampered = new URL(signedLink);
    const original = tampered.searchParams.get('token');
    if (original === null) return;
    tampered.searchParams.set('token', `${original}tampered`);
    const response = await request(tampered, { Range: 'bytes=0-1023' }, result);
    result.ok = response.status >= 400 && response.status < 500;
    await response.body?.cancel();
  });

  await step('renew', async result => {
    if (!selected) return;
    const data = await api(`/v2/episodes/${encodeURIComponent(selected.id)}`, result);
    const audio = data?.episode?.audio;
    result.ok = typeof audio?.url === 'string' && audio.url.length > 0
      && Date.parse(audio.expiresAt) > Date.now();
  });

  return { steps, ok: steps.every(result => result.ok) };
}

export async function main(env = process.env, { fetchImpl = fetch, log = console.log } = {}) {
  if (!env.AUDIO_CHECK_BASE || !env.AUDIO_CHECK_TOKEN) return 2;
  const result = await runAudioCheck({ base: env.AUDIO_CHECK_BASE, token: env.AUDIO_CHECK_TOKEN, fetchImpl });
  for (const step of result.steps) {
    const outcome = step.status === 'skipped' ? 'skipped' : step.ok ? 'ok' : 'failed';
    log(`${step.name} ${outcome} ${step.status} ${step.bytes}`);
  }
  return result.ok ? 0 : 1;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  process.exitCode = await main();
}
