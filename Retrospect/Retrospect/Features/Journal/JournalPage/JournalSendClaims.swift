//
//  JournalSendClaims.swift
//  Which row in today's thread is a send's own (5b · M08): a send has only its words to go by, so it
//  claims a row with them that it can tell from the rows already there.
//
import Foundation

struct JournalSendClaims {
    /// Sends waiting for a new row with their words, whether it arrives before or after the send returns.
    private var awaiting: [Awaited] = []
    /// Every row ever claimed for a send, so one row is never claimed twice.
    private var claimed: Set<String> = []
    /// The sends still on their way.
    private var out: Set<UUID> = []
    /// The row a send still on its way has claimed: one that saves nothing gives its row back.
    private var taken: [UUID: String] = [:]

    /// A send begins: what it knows of today's rows now is how it tells its own row later.
    mutating func begin(words: String, today: Flows.Loadable<[Flows.Journal.Entry]>) -> UUID {
        let known: Awaited.Known = switch today {
        case .loading: .loading
        case .failed: .unseen
        case let .loaded(entries): .rows(Set(entries.map(\.id)))
        }
        let send = Awaited(words: words, known: known)
        awaiting.append(send)
        out.insert(send.id)
        return send.id
    }

    /// The send returned. One that saved nothing waits for no row, and the row it claimed on the way
    /// was never its own: that row is returned, unclaimed, for the model to stop watching.
    mutating func end(_ id: UUID, saved: Bool) -> String? {
        out.remove(id)
        let row = taken.removeValue(forKey: id)
        guard !saved else { return nil }
        awaiting.removeAll { $0.id == id }
        if let row {
            claimed.remove(row)
        }
        return row
    }

    /// The row is a send's: claimed already, or the one a waiting send would claim.
    func arriving(_ entry: Flows.Journal.Entry) -> Bool {
        claimed.contains(entry.id) || awaiting.contains { $0.claims(entry) }
    }

    /// Claims the rows of sends that arrived since the last look (oldest send first), and returns their ids in order.
    mutating func claim(in entries: [Flows.Journal.Entry]) -> [String] {
        guard !awaiting.isEmpty else { return [] }
        var rows: [String] = []
        for entry in entries where !claimed.contains(entry.id) {
            guard let index = awaiting.firstIndex(where: { $0.claims(entry) }) else { continue }
            let send = awaiting.remove(at: index)
            if out.contains(send.id) {
                taken[send.id] = entry.id
            }
            claimed.insert(entry.id)
            rows.append(entry.id)
        }
        return rows
    }
}

/// A send waiting for its row.
private struct Awaited {
    /// What the send knew of today's rows when it began.
    enum Known {
        /// Today was still loading: any row may be an older one, so it claims none.
        case loading
        /// The load had failed: a row a later load brings back is already sent, so only a row still
        /// on its way out can be this send's.
        case unseen
        /// Today's rows: any other row is new.
        case rows(Set<String>)
    }

    let id = UUID()
    let words: String
    let known: Known

    func claims(_ entry: Flows.Journal.Entry) -> Bool {
        guard words == entry.text else { return false }
        switch known {
        case .loading: return false
        case .unseen: return entry.delivery != .sent
        case let .rows(before): return !before.contains(entry.id)
        }
    }
}
