import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { BatchResponse, ConnectedIn, ConnectedResponse, DeviceBatchIn } from '../src/sources/batch.js';
import { SourcesResponse } from '../src/sources/map.js';
import { SOURCE_COPY, DRAFT_IDS } from '../src/sources/copy.js';
import { INTEGRATION_CATALOG } from '../src/services/integration-catalog.js';
import { ImportCreateRequest, ImportCompleteRequest, ImportCreateResponse, ImportStateResponse } from '../src/imports/doors.js';

test('contract 06 import fixtures match the doors strict schemas', () => {
  for (const [name, schema, response] of [
    ['import.create.request.json', ImportCreateRequest, false],
    ['import.create.request.youtube.json', ImportCreateRequest, false],
    ['import.complete.request.json', ImportCompleteRequest, false],
    ['import.create.response.json', ImportCreateResponse, true],
    ['import.complete.response.json', ImportStateResponse, true],
    ['import.get.response.json', ImportStateResponse, true],
  ] as const) {
    const fixture = JSON.parse(readFileSync(join(__dirname, '../../docs/team/contracts/fixtures/06', name), 'utf8'));
    const value = response ? fixture.data : fixture;
    assert.deepEqual(schema.parse(value), value, name);
  }
});

test('contract 06 sources fixtures decode, including the nullable shape', () => {
  for (const name of ['sources.json', 'sources.minimal.json']) {
    const fixture = JSON.parse(readFileSync(join(__dirname, '../../docs/team/contracts/fixtures/06', name), 'utf8'));
    assert.deepEqual(SourcesResponse.parse(fixture.data), fixture.data);
  }
  assert.deepEqual(Object.keys(SOURCE_COPY).sort(), INTEGRATION_CATALOG.map((e) => e.id).sort());
  for (const copy of Object.values(SOURCE_COPY)) {
    for (const value of Object.values(copy)) if (typeof value === 'string') assert.equal(value, value.toLowerCase());
  }
});

// The founder approves these fifteen on his walk list; do not clear a flag without that walk.
test('the fifteen draft copy rows are marked per row and never sent as a field', () => {
  assert.deepEqual([...DRAFT_IDS].sort(), ['apple_music', 'calendar', 'claude', 'contacts', 'gmail', 'google_docs', 'grok', 'linkedin', 'netflix', 'photos', 'reddit', 'screen_time', 'spotify', 'tiktok', 'x']);
  for (const id of ['google_calendar', 'healthkit', 'youtube', 'chatgpt']) assert.equal(SOURCE_COPY[id]!.draft, false);
  for (const text of ['google_docs', 'gmail'].map((id) => SOURCE_COPY[id]!.reads!)) assert.doesNotMatch(text, /choose/);
});

test('the four device-door fixtures decode against the door schemas', () => {
  const read = (name: string) => JSON.parse(readFileSync(join(__dirname, '../../docs/team/contracts/fixtures/06', name), 'utf8'));
  assert.deepEqual(DeviceBatchIn.parse(read('source.batch.request.json')), read('source.batch.request.json'));
  assert.deepEqual(BatchResponse.parse(read('source.batch.response.json').data), read('source.batch.response.json').data);
  assert.deepEqual(ConnectedIn.parse(read('source.connected.request.json')), read('source.connected.request.json'));
  assert.deepEqual(ConnectedResponse.parse(read('source.connected.response.json').data), read('source.connected.response.json').data);
});
