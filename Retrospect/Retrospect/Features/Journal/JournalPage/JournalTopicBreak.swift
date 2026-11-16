//
//  JournalTopicBreak.swift
//  B.topic-break (change 36 · F137, F159 pick 5): where the one endless thread turns, a quiet line with
//  "new topic" between its two halves, and the earlier topic steps back (the page dims it to
//  opacity.pending). A break that arrives while you look comes into focus (the page's blur-replace:
//  curve.standard over motion.duration.slow); one that loads with the thread is simply there.
//  Where the breaks fall comes from `Flows.TopicBreakSource` (a stopgap local rule for now).
//
//  The page draws the line in one row with the entry it opens (f193).
//
import SwiftUI

struct JournalTopicBreak: View {
    var body: some View {
        HStack(spacing: RDimension.space3) {
            line
            Text("new topic")
                .rText(.label)
                .foregroundStyle(RColor.textLabel)
                .fixedSize()
            line
        }
        .padding(.vertical, RDimension.space3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("new topic")
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("journal.topicBreak")
    }

    private var line: some View {
        RColor.borderStrong
            .frame(height: RDimension.sizeBorderDefault)
            .frame(maxWidth: .infinity)
    }
}
