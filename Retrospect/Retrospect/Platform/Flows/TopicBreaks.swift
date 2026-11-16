//
//  TopicBreaks.swift
//  B.topic-break (change 36 · F137 F159): where the one endless journal thread turns to something new.
//  The thread shows a quiet "new topic" line there, and what came before it steps back.
//
//  STOPGAP. The real answer is the server's break detector (change 36 step 2: a long gap, or an embedding
//  distance plus a cheap model check, written to `journal_threads`). It is not built yet, so the phone
//  marks a break by one local rule: a gap of more than `GapTopicBreaks.gap` between two entries. When the
//  server sends its breaks, a source that reads them replaces this one behind the same seam
//  (`Flows.TopicBreakSource`); nothing on the page changes.
//
import Foundation

extension Flows {
    /// Says which entries open a new topic in the thread (oldest first). The page asks it once per thread.
    protocol TopicBreakSource: Sendable {
        /// The ids of the entries that start a new topic. Never the first entry: a break sits between two.
        func opensTopic(_ entries: [Journal.Entry]) -> Set<String>
    }

    /// The stopgap rule: a new topic after a long quiet gap. Local only; nothing is sent or stored.
    struct GapTopicBreaks: TopicBreakSource {
        /// The quiet that counts as a new topic: three hours.
        static let gap: TimeInterval = 3 * 60 * 60

        func opensTopic(_ entries: [Journal.Entry]) -> Set<String> {
            let ordered = entries.sorted { $0.createdAt < $1.createdAt }
            var opens: Set<String> = []
            for (earlier, later) in zip(ordered, ordered.dropFirst())
                where later.createdAt.timeIntervalSince(earlier.createdAt) > Self.gap {
                opens.insert(later.id)
            }
            return opens
        }
    }
}
