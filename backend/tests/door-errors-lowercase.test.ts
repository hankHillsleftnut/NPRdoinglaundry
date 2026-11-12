import assert from 'node:assert/strict';
import test from 'node:test';
import { DOOR_ERRORS } from '../src/doors/errors.js';

// M12: every plain-words error message the app can show is lowercase, like the rest of the app's copy.
test('every door error message is lowercase', () => {
  for (const [code, { message }] of Object.entries(DOOR_ERRORS)) {
    assert.equal(message, message.toLowerCase(), `${code}: "${message}"`);
  }
});
