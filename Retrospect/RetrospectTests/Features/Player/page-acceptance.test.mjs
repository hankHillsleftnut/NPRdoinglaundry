import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const source = path => readFileSync(new URL(`../../../Retrospect/${path}`, import.meta.url), 'utf8');

test('the page labels the current chapter above its transcript', () => {
  const sheet = source('Features/Player/PlayerSheet.swift');
  assert.match(sheet, /if let reading = model\.readingTitle/);
  assert.match(sheet, /Text\(reading\)/);
  assert.ok(sheet.indexOf('Text(reading)') < sheet.indexOf('TranscriptColumn('));
  const model = source('Features/Player/PlayerSheetModel.swift');
  assert.match(model, /var readingTitle: String\?/);
  assert.match(model, /playback\.currentPart/);
});

test('lyrics: the line being read is bright and lifted a little, the rest much fainter (P.lyrics, F247)', () => {
  const transcript = source('Features/Player/Components/TranscriptColumn.swift');
  assert.match(transcript, /case \.playing: RColor\.textPrimary/);
  assert.match(transcript, /case \.around: RColor\.textDisabled/);
  assert.match(transcript, /RNumber\.motionScaleLyricLine/);
  assert.ok(/struct LyricRowLayout: SwiftUI\.Layout/.test(transcript),
    'the row layout must conform to SwiftUI.Layout, avoiding the app Layout type');
});

test('page content is capped and Reduce Motion fades without a slide', () => {
  const host = source('DesignSystemV2/Components/RSheetHost.swift');
  const start = host.indexOf('if request.detent == .page');
  const page = host.slice(start, host.indexOf('} else {', start));
  assert.match(page, /layoutSheetMaxWidth/);
  assert.match(host, /offset\(y: reduceMotion \? RDimension.space0 : RSheetProgress.offset/);
  assert.match(host, /opacity\(reduceMotion \? RSheetProgress.scrimOpacity\(progress\) : 1\)/);
});
