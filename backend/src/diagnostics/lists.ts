/**
 * The closed lists that need nothing else: screens, sheets, controls and
 * failures (ids.ts says why they are closed, and how to change them). They are
 * a file of their own because ids.ts reads every door group for its routes, so
 * a door that names a screen reads it from here, not in a circle.
 */

/** Beta 1's screens (first-ship.md): the new journal and gate, the old screens as one id each, and first run's two (FR.doors). */
export const DIAGNOSTIC_SCREENS = [
  'sign_in',
  'invite_gate',
  'waitlist',
  'youre_in',
  'update_required',
  'journal',
  'brief',
  'entries',
  'entry',
  'settings',
  'legacy.onboarding',
  'legacy.podcasts',
  'legacy.goals',
  'legacy.you',
  'legacy.settings',
  'first_run',
  'first_episode',
  // 29 Dec: the tabs, and which step of the first run is up (one `first_run` id hid where people give up).
  'podcasts',
  'goals',
  'you',
  'first_run.questions',
  'first_run.privacy',
  'first_run.connect',
  'first_run.questions_rest',
  'first_run.getting_ready',
  'first_run.tease',
  'first_run.paywall',
] as const;

export const DIAGNOSTIC_SHEETS = [
  'player',
  'message_menu',
  'send_report',
  'share_invite',
  'say_something',
] as const;

/** Named controls, never their label text. */
export const DIAGNOSTIC_CONTROLS = [
  'sign_in.apple',
  'invite.redeem',
  'invite.join_waitlist',
  'youre_in.begin',
  'update.open_store',
  'composer.send',
  'composer.mic_start',
  'composer.mic_stop',
  'composer.mic_cancel',
  'message.retry',
  'message.menu',
  'brief.play',
  'brief.pause',
  'brief.skip_back',
  'brief.skip_forward',
  'brief.scrub',
  'brief.enable',
  'guess.right',
  'guess.not_quite',
  'drawer.open',
  'drawer.close',
  'entries.open_entry',
  'entry.back',
  'settings.open',
  'report.open',
  'report.send',
  'report.shake_switch',
  'state.try_again',
  'first_run.send',
  'first_episode.play',
  'first_episode.continue',
  'feedback.open',
  'feedback.send',
  'sign_in.google',
  'source.connect',
] as const;

/** `Flows.Failure.Kind` in the app (Platform/Flows/FlowTypes.swift), snake_case. */
export const DIAGNOSTIC_FAILURES = [
  'network',
  'server',
  'not_found',
  'rate_limited',
  'spend_limited',
  'update_required',
  'signed_out',
  'invite_required',
  'suspended',
  'invalid_credentials',
  'invite_invalid',
  'invite_used',
  'invite_expired',
  'invalid',
  'unknown',
] as const;
