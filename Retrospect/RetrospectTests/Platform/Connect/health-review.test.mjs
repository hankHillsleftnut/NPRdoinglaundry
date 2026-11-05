import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import assert from 'node:assert/strict';

const source = path => readFileSync(new URL(`../../../Retrospect/Platform/${path}`, import.meta.url), 'utf8');

test('system Health uses readable evidence, never legacy authorization or capability as permission', () => {
  const health = source('Connect/HealthSource.swift');
  assert.doesNotMatch(health, /hasHealthKitPermissions\(|HealthKitManager.shared.requestAuthorization/);
  assert.match(health, /healthStore\.requestAuthorization/);
  assert.match(health, /healthKitEnabled/);
  assert.match(health, /hasReadableData/);
  assert.match(health, /Calendar\(identifier: \.gregorian\)/);
});

test('foreground, persisted checks and Gregorian connector keys are wired', () => {
  assert.match(source('AppEnvironment.swift'), /await person\?\.group\(PersonStack.Connect\.self\)\.syncHealthIfDue\(\)/);
  assert.match(source('PersonStack+Connect.swift'), /health\.flatMap/);
  const connector = source('Connect/HealthConnector.swift');
  assert.match(connector, /touchSourceCursor\(sourceID\)/);
  assert.match(connector, /Calendar\(identifier: \.gregorian\)/);
});

test('source delivery verifies server state and preserves refused work', () => {
  const outbox = source('Store/OutboxSources.swift');
  assert.match(outbox, /\$0\.status != \.done/);
  assert.match(outbox, /GetSources\(\)/);
  assert.match(outbox, /status == \.connected \|\| .*status == \.syncing/);
  assert.match(source('Store/OutboxOnboarding.swift'), /operation == \.sourceBatch/);
  assert.match(source('Store/Outbox.swift'), /rewindSourceCursor/);
});

test('the outbox clock documents the actual UTC day', () => {
  const tests = readFileSync(new URL('../Store/OutboxSourcesTests.swift', import.meta.url), 'utf8');
  assert.equal(new Date(1_793_620_800 * 1000).toISOString(), '2026-11-02T12:00:00.000Z');
  assert.match(tests, /1_793_620_800\) \/\/ 2026-11-02T12:00:00Z/);
});
