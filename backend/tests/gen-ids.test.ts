import assert from 'node:assert/strict';
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
import test from 'node:test';
import { deriveName, generate, IDS, OUTPUT_PATHS } from '../scripts/gen-ids.js';

const root = resolve(__dirname, '../..');

for (const key of ['fixture', 'swift'] as const) {
  test(`generated ${key} equals committed bytes`, () => {
    assert.equal(generate()[key], readFileSync(join(root, OUTPUT_PATHS[key]), 'utf8'));
  });
}

// Frozen from the hand-written enums: all 110 public case names, in fixture order.
const names = {
  screens: 'sign_in=signIn invite_gate=inviteGate waitlist=waitlist youre_in=youreIn update_required=updateRequired journal=journal brief=brief entries=entries entry=entry settings=settings legacy.onboarding=legacyOnboarding legacy.podcasts=legacyPodcasts legacy.goals=legacyGoals legacy.you=legacyYou legacy.settings=legacySettings first_run=firstRun first_episode=firstEpisode podcasts=podcasts goals=goals you=you first_run.questions=firstRunQuestions first_run.privacy=firstRunPrivacy first_run.connect=firstRunConnect first_run.questions_rest=firstRunQuestionsRest first_run.getting_ready=firstRunGettingReady first_run.tease=firstRunTease first_run.paywall=firstRunPaywall',
  sheets: 'player=player message_menu=messageMenu send_report=sendReport share_invite=shareInvite say_something=saySomething',
  controls: 'sign_in.apple=signInApple invite.redeem=inviteRedeem invite.join_waitlist=inviteJoinWaitlist youre_in.begin=youreInBegin update.open_store=updateOpenStore composer.send=composerSend composer.mic_start=composerMicStart composer.mic_stop=composerMicStop composer.mic_cancel=composerMicCancel message.retry=messageRetry message.menu=messageMenu brief.play=briefPlay brief.pause=briefPause brief.skip_back=briefSkipBack brief.skip_forward=briefSkipForward brief.scrub=briefScrub brief.enable=briefEnable guess.right=guessRight guess.not_quite=guessNotQuite drawer.open=drawerOpen drawer.close=drawerClose entries.open_entry=entriesOpenEntry entry.back=entryBack settings.open=settingsOpen report.open=reportOpen report.send=reportSend report.shake_switch=reportShakeSwitch state.try_again=stateTryAgain first_run.send=firstRunSend first_episode.play=firstEpisodePlay first_episode.continue=firstEpisodeContinue feedback.open=feedbackOpen feedback.send=feedbackSend sign_in.google=signInGoogle source.connect=sourceConnect',
  routes: '/v2/access=access /v2/account=account /v2/auth/apple=authApple /v2/auth/google=authGoogle /v2/auth/refresh=authRefresh /v2/auth/signout=authSignout /v2/briefs=briefs /v2/briefs/:id=briefsById /v2/briefs/enabled=briefsEnabled /v2/briefs/latest=briefsLatest /v2/conversation=conversation /v2/conversation/stream=conversationStream /v2/corrections=corrections /v2/corrections/confirm=correctionsConfirm /v2/devices=devices /v2/devices/:token=devicesByToken /v2/diagnostics=diagnostics /v2/entitlement=entitlement /v2/entries=entries /v2/entries/:id=entriesById /v2/entries/:id/took=entriesByIdTook /v2/entries/today=entriesToday /v2/episodes/:id=episodesById /v2/episodes/:id/claims/:claimId=episodesByIdClaimsByClaimId /v2/episodes/:id/feedback=episodesByIdFeedback /v2/goals=goals /v2/guesses=guesses /v2/guesses/:id=guessesById /v2/guesses/:id/why=guessesByIdWhy /v2/invites/check=invitesCheck /v2/invites/mine=invitesMine /v2/invites/redeem=invitesRedeem /v2/knows-you=knowsYou /v2/meta=meta /v2/onboarding/answers=onboardingAnswers /v2/onboarding/complete=onboardingComplete /v2/onboarding/goals=onboardingGoals /v2/podcasts=podcasts /v2/sources=sources /v2/sources/:id/connect=sourcesByIdConnect /v2/waitlist=waitlist /v2/you/portrait=youPortrait /v2/you/sources/:kind/:id=youSourcesByKindById',
};

test('derivation preserves every existing Swift name and separator rule', () => {
  let count = 0;
  for (const [kind, expected] of Object.entries(names)) {
    for (const pair of expected.split(' ')) {
      const [id, name] = pair.split('=');
      assert.equal(deriveName(id!, kind === 'routes'), name, id);
      count++;
    }
  }
  assert.equal(count, 110);
  assert.equal(deriveName('legacy.onboarding'), 'legacyOnboarding');
  assert.equal(deriveName('sign_in.apple'), 'signInApple');
  assert.equal(deriveName('/v2/episodes/:id/claims/:claimId', true), 'episodesByIdClaimsByClaimId');
  assert.equal(deriveName('/v2/knows-you', true), 'knowsYou');
});

test('invalid names fail with the offending id', () => {
  for (const id of ['class', 'self', 'actor', 'foo..bar', 'foo_', '9invalid']) {
    assert.throws(() => generate({ ...IDS, screens: [id] }), (error: Error) => error.message.includes(id));
  }
  for (const id of ['/v2/foo//bar', '/v2/foo-', '/v2/:', '/v2/class']) {
    assert.throws(() => generate({ ...IDS, routes: [id] }), (error: Error) => error.message.includes(id));
  }
  for (const [first, id] of [['foo.bar', 'foo_bar'], ['/v2/foo-bar', '/v2/fooBar']] as const) {
    const lists = id.startsWith('/') ? { routes: [first, id] } : { screens: [first, id] };
    assert.throws(() => generate({ ...IDS, ...lists }), (error: Error) => error.message.includes(id));
  }
});

test('--check reports both stale files without writing, then succeeds after regeneration', () => {
  const copy = mkdtempSync(join(tmpdir(), 'gen-ids-'));
  try {
    mkdirSync(join(copy, 'backend/scripts'), { recursive: true });
    cpSync(join(root, 'backend/src'), join(copy, 'backend/src'), { recursive: true });
    cpSync(join(root, 'backend/scripts/gen-ids.ts'), join(copy, 'backend/scripts/gen-ids.ts'));
    symlinkSync(join(root, 'backend/node_modules'), join(copy, 'backend/node_modules'), 'dir');
    for (const path of Object.values(OUTPUT_PATHS)) {
      mkdirSync(resolve(copy, path, '..'), { recursive: true });
      cpSync(join(root, path), join(copy, path));
    }
    const input = join(copy, 'backend/src/diagnostics/lists.ts');
    writeFileSync(input, readFileSync(input, 'utf8').replace("'sign_in',", "'sign_in', 'test_screen',"));
    const run = (...args: string[]) => spawnSync(process.execPath,
      ['--import', 'tsx', join(copy, 'backend/scripts/gen-ids.ts'), ...args],
      { cwd: join(root, 'backend'), encoding: 'utf8' });
    const stale = run('--check');
    assert.equal(stale.status, 1, stale.stderr);
    for (const path of Object.values(OUTPUT_PATHS)) {
      assert.ok((stale.stdout + stale.stderr).includes(path));
      assert.equal(readFileSync(join(copy, path), 'utf8'), readFileSync(join(root, path), 'utf8'));
    }
    const written = run();
    assert.equal(written.status, 0, written.stderr);
    for (const path of Object.values(OUTPUT_PATHS)) {
      assert.ok(readFileSync(join(copy, path), 'utf8').includes('test_screen'));
    }
    const clean = run('--check');
    assert.equal(clean.status, 0, clean.stderr);
  } finally {
    rmSync(copy, { recursive: true, force: true });
  }
});
