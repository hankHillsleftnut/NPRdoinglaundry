//
//  JournalViewModel+Topics.swift
//  The thread's items (your journals, the one guess) and, with B.topic-break (change 36 · F137 F159), where
//  its "new topic" lines fall and what steps back. Split out of `JournalViewModel` only for size.
//
import Foundation

extension JournalViewModel.Item {
    var isTopicBreak: Bool {
        if case .topicBreak = self {
            true
        } else {
            false
        }
    }
}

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
    /// just completed, which stays last so you see it land. With `showsReplies` (change 5, the thread
    /// of messages) Retro's words follow each message they answer, and the guess comes after them.
    static func items(
        entries: [Journal.Entry],
        acknowledgement: (String) -> String?,
        guess: Journal.Guess?,
        newest: String? = nil,
        opensTopic: Set<String> = [],
        showsReplies: Bool = false,
        thinking: (String) -> Bool = { _ in false },
        needsPlan: (String) -> Bool = { _ in false }
    ) -> [Item] {
        var items: [Item] = []
        var lastAcknowledged: Int?
        for entry in entries {
            // change 36: a quiet "new topic" line where the thread turns, never before the first entry
            if opensTopic.contains(entry.id), !items.isEmpty {
                items.append(.topicBreak(before: entry.id))
            }
            items.append(.mine(entry))
            let mine = items.count - 1
            guard entry.delivery == .sent, let id = entry.clientEntryId else { continue }
            // 5b (24b): while Retro is still writing, its thinking dots stand where the reply will appear
            if showsReplies, thinking(id) {
                items.append(.thinking(after: entry.id))
                continue
            }
            // PW.everyone: the reply needs a plan: one quiet line that opens the plans, in place of silence (and of
            // the fixed line, which would read as an answer)
            if showsReplies, needsPlan(id) {
                items.append(.needsPlan(after: entry.id))
                continue
            }
            guard let words = acknowledgement(id) else { continue }
            // change 5: Retro's words follow the message they answer (a silent reply says nothing)
            if showsReplies, !words.isEmpty {
                items.append(.retro(after: entry.id, text: words))
            }
            // the line is drawn with the entry it opens: the guess goes before the line, never between the two
            let opensHere = mine > 0 && items[mine - 1].isTopicBreak
            lastAcknowledged = entry.id == newest ? (opensHere ? mine - 1 : mine) : items.count
        }
        // A declined guess stays for the session, dimmed (C28); an expired or unknown one is gone.
        if let guess, guess.status == .offered || guess.status == .confirmed || guess.status == .declined, let at = lastAcknowledged {
            items.insert(.guess(guess), at: at)
        }
        return items
    }

    /// Retro's words for a message, by its outbox key: through the thread source (change 5's seam), else the data's.
    func retroWords(in entries: [Journal.Entry]) -> (String) -> String? {
        let source = threadSource ?? Flows.EntriesThreadSource(data: data)
        let byKey = Self.byKey(entries)
        return { key in byKey[key].flatMap(source.retroWords(for:)) }
    }

    /// Whether Retro is still writing its reply to a message, by its outbox key (5b's thinking dots).
    func retroThinking(in entries: [Journal.Entry]) -> (String) -> Bool {
        let source = threadSource ?? Flows.EntriesThreadSource(data: data)
        let byKey = Self.byKey(entries)
        return { key in byKey[key].map(source.retroThinking(for:)) ?? false }
    }

    /// PW.everyone: whether Retro's reply to a message was refused for want of a plan, by its outbox key.
    func retroNeedsPlan(in entries: [Journal.Entry]) -> (String) -> Bool {
        let source = threadSource ?? Flows.EntriesThreadSource(data: data)
        let byKey = Self.byKey(entries)
        return { key in byKey[key].map(source.needsPlan(for:)) ?? false }
    }

    private static func byKey(_ entries: [Journal.Entry]) -> [String: Journal.Entry] {
        Dictionary(entries.compactMap { entry in entry.clientEntryId.map { ($0, entry) } }, uniquingKeysWith: { first, _ in first })
    }
}
