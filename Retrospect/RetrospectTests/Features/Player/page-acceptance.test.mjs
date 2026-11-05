import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const source = path => readFileSync(new URL(`../../../Retrospect/${path}`, import.meta.url), 'utf8');

test('the page labels the current chapter above its transcript', () => {
  const sheet = source('Features/Player/PlayerSheet.swift');
  assert.match(sheet, /Text\(model\.readingTitle\)/);
  assert.ok(sheet.indexOf('Text(model.readingTitle)') < sheet.indexOf('TranscriptColumn('));
  const model = source('Features/Player/PlayerSheetModel.swift');
  assert.match(model, /var readingTitle: String/);
  assert.match(model, /playback\.currentPart/);
});

test('only the current words are bold, with bold widths reserved for wrapping', () => {
  const transcript = source('Features/Player/Components/TranscriptColumn.swift');
  assert.match(transcript, /\.bold\(isCurrent\)/);
  assert.match(transcript, /\.bold\(\)\s*\.hidden\(\)/);
  assert.ok(/struct TranscriptWordsLayout: SwiftUI\.Layout/.test(transcript),
    'the word layout must conform to SwiftUI.Layout, avoiding the app Layout type');
});

test('page content is capped and Reduce Motion fades without a slide', () => {
  const host = source('DesignSystemV2/Components/RSheetHost.swift');
  const start = host.indexOf('if request.detent == .page');
  const page = host.slice(start, host.indexOf('} else {', start));
  assert.match(page, /layoutSheetMaxWidth/);
  assert.match(host, /offset\(y: reduceMotion \? RDimension.space0 : RSheetProgress.offset/);
  assert.match(host, /opacity\(reduceMotion \? RSheetProgress.scrimOpacity\(progress\) : 1\)/);
});
