import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import { test } from 'node:test';

const root = 'Retrospect/Retrospect/';
test('one unset build value configures the client and callback registration', () => {
  const plist = readFileSync(root + 'Info.plist', 'utf8');
  assert.match(plist, /<key>GoogleSignInClientIDPrefix<\/key>\s*<string>\$\(GOOGLE_SIGN_IN_CLIENT_ID_PREFIX\)<\/string>/);
  assert.match(plist, /<string>com\.googleusercontent\.apps\.\$\(GOOGLE_SIGN_IN_CLIENT_ID_PREFIX\)<\/string>/);
  assert.doesNotMatch(plist, /<key>GIDClientID<\/key>/);
});
test('live Google uses PKCE, callback state validation, and the strict backend body', () => {
  const source = readFileSync(root + 'Platform/Session/GoogleSignIn.swift', 'utf8');
  assert.match(source, /ASWebAuthenticationSession/);
  assert.match(source, /SHA256\.hash/);
  assert.match(source, /name: "code_challenge_method", value: "S256"/);
  assert.match(source, /values\("state"\) == \[state\]/);
  assert.match(source, /GoogleSignInBody\(idToken: idToken, rawNonce: nonce.raw\)/);
  assert.doesNotMatch(source, /import GoogleSignIn|client_secret|print\(/);
});
