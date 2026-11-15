//
//  JournalViewModel+Topics.swift
//  The thread's items (your journals, the one guess) and, with B.topic-break (change 36 · F137 F159), where
//  its "new topic" lines fall and what steps back. Split out of `JournalViewModel` only for size.
//
import Foundation

extension JournalViewModel {
    /// The ids of the entries a "new topic" line opens (the line is drawn with its entry).
    static func opensTopic(_ items: [Item]) -> Set<String> {
        Set(items.compactMap {
            if case let .topicBreak(before) = $0 {
                before
            } else {
                nil
            }
        })
    }

    /// F159 pick 5: everything before the thread's last topic break steps back (its ids); nothing does without one.
    static func earlierTopic(_ items: [Item]) -> Set<String> {
        guard let last = items.lastIndex(where: {
            if case .topicBreak = $0 {
                true
            } else {
                false
            }
        }) else { return [] }
        return Set(items[..<last].map(\.id))
    }

    /// The thread from today's entries: your journals, each carrying its own date and time, and
    /// the one guess after your last acknowledged entry, but never after `newest`, the journal you
    /// just completed, which stays last so you see it land. Nothing answers an entry in the thread:
    /// the acknowledgement stays in the data, and only places the guess.
    static func items(
        entries: [Journal.Entry],
        acknowledgement: (String) -> String?,
        guess: Journal.Guess?,
        newest: String? = nil,
        opensTopic: Set<String> = []
    ) -> [Item] {
        var items: [Item] = []
        var lastAcknowledged: Int?
        for entry in entries {
            // change 36: a quiet "new topic" line where the thread turns, never before the first entry
            if opensTopic.contains(entry.id), !items.isEmpty {
                items.append(.topicBreak(before: entry.id))
            }
            items.append(.mine(entry))
            if entry.delivery == .sent, let id = entry.clientEntryId, acknowledgement(id) != nil {
                lastAcknowledged = entry.id == newest ? items.count - 1 : items.count
            }
        }
        // A declined guess stays for the session, dimmed (C28); an expired or unknown one is gone.
        if let guess, guess.status == .offered || guess.status == .confirmed || guess.status == .declined, let at = lastAcknowledged {
            items.insert(.guess(guess), at: at)
        }
        return items
    }
}
