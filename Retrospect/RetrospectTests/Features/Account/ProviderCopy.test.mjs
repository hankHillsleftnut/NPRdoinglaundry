import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

const app = new URL('../../../Retrospect/', import.meta.url);
const source = path => readFileSync(new URL(path, app), 'utf8');

test('live account and reports carry the stored provider without an Apple fallback', () => {
  const page = source('Features/Account/LiveAccountPage.swift');
  assert.match(page, /signedInCredentials/);
  assert.match(page, /provider: provider/);
  assert.doesNotMatch(source('Features/Account/SignOutSheet.swift'), /provider\s*=\s*"apple"/);
  assert.doesNotMatch(source('Features/Settings/Trust/AccountSettingsPage.swift'), /provider\s*=\s*"apple"/);
  assert.match(source('Features/Settings/SettingsDestinations+Trust.swift'), /signedInWith: context.signedInWith/);
  assert.doesNotMatch(source('Features/Diagnostics/LiveReportMount.swift'), /provider: \.apple/);
});

test('full Google client ids are normalized before prefix validation', () => {
  const google = source('Platform/Session/GoogleSignIn.swift');
  assert.match(google, /hasSuffix\(suffix\)/);
  assert.match(google, /dropLast\(suffix.count\)/);
  assert.match(google, /windows.first \?\? ASPresentationAnchor\(\)/);
  assert.match(google, /logger.error\("google_authorization_failed"\)/);
  assert.doesNotMatch(google, /logger\.[a-z]+\([^\n]*\\\(/);
});
