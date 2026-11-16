//
//  TopicBreaks.swift
//  B.topic-break (change 36 · F137 F159): where the one endless journal thread turns to something new.
//  The thread shows a quiet "new topic" line there, and what came before it steps back.
//
//  The server's break detector decides (change 36 step 2: a long gap, or an embedding distance plus a cheap model
//  check, written to `journal_threads`); 24b reads it through `Flows.ServerTopicBreaks` (LiveThreads.swift). The
//  local rule here (a gap of more than `GapTopicBreaks.gap` between two entries) is only the offline fallback: before
//  the server has threads, and for a message still on the phone. Nothing on the page changes between them.
//
import Foundation

extension Flows {
    /// Says which entries open a new topic in the thread (oldest first). The page asks it once per thread.
    @MainActor
    protocol TopicBreakSource {
        /// The ids of the entries that start a new topic. Never the first entry: a break sits between two.
        func opensTopic(_ entries: [Journal.Entry]) -> Set<String>
    }

    /// The fallback rule: a new topic after a long quiet gap. Local only; nothing is sent or stored.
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
