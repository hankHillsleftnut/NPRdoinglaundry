import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const app = new URL('../../Retrospect/', import.meta.url);
const source = path => readFileSync(new URL(path, app), 'utf8');

test('Podcasts explains what episodes contain and what they come from in both builds', () => {
  const page = source('Features/Podcasts/PodcastsPage.swift');
  assert.ok(page.includes('static let emptyLine = "your episodes bring together what you\'ve shared."'));
  assert.ok(page.includes('static let emptySubline = "they appear here as you write or talk about your days."'));
  assert.match(page, /case \.empty:\s+(\/\/[^\n]*\s+)?REmptyPageScroll \{\s+REmptyLine\(line: Self\.emptyLine, subline: Self\.emptySubline/);
  const debug = source('Features/Podcasts/Debug/PodcastsUndrawnStates.swift');
  assert.match(debug, /static var emptyLine: String \{\s+PodcastsPage\.emptyLine/);
  assert.match(debug, /case \.empty:\s+REmptyPageScroll \{\s+REmptyLine\(line: Self\.emptyLine, subline: PodcastsPage\.emptySubline/);
});

test('Goals explains what will be noticed and how sharing fills the page', () => {
  const words = source('Features/Goals/GoalRead+Words.swift');
  assert.ok(words.includes('static let empty = "What you want and what you\'re working towards will appear here. Retro looks for these in what you write or say."'));
  assert.match(source('Features/Goals/GoalsReadPage.swift'), /case \.empty:\s+REmptyLine\(line: GoalReadWords\.empty, /);
});

test('You explains what answers are based on when nothing is found', () => {
  const words = source('Platform/Flows/YouTab.swift');
  assert.ok(words.includes('case .nothingFound: "answers about you appear here, drawn from what you share. try writing or talking about what\'s on your mind."'));
  assert.match(source('Features/You/YouPage.swift'), /if answer\.kind == \.abstained, let reason = answer\.abstainReason \{\s+REmptyLine\(line: reason\.words\)/);
});

test('Journal drawer explains that saved words appear by day', () => {
  assert.match(source('Features/Entries/Drawer/DrawerPage.swift'), /case \.empty:[^}]*?REmptyLine\(\s+line: "your words, gathered by day\.",\s+subline: "write or say anything in your journal to keep it here\."/);
});
