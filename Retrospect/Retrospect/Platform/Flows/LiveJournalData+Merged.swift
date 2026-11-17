//
//  LiveJournalData+Merged.swift
//  PL3.1a: today's page from the server's list and the rows written on this phone (moved out of
//  `LiveJournalData.swift` to keep it under the file-length limit; nothing here changed).
//
import Foundation

extension LiveJournalData {
    /// The server's list and the rows written here, oldest first, one entry each. A row that is sent
    /// and also in the list takes the server's copy (its reading, its createdAt); a row still on
    /// the phone keeps its own state. The identity of a row never changes from waiting to sent.
    static func merged(server: [Journal.Entry], rows: [Store.EntryRow]) -> [Journal.Entry] {
        let rowByID = Dictionary(rows.map { ($0.localID, $0) }) { first, _ in first }
        var entries: [Journal.Entry] = []
        var placed: Set<String> = []
        for entry in server {
            if let key = entry.clientEntryId, let row = rowByID[key], row.syncState != .sent {
                continue
            }
            entries.append(entry)
            if let key = entry.clientEntryId {
                placed.insert(key)
            }
        }
        for row in rows where !placed.contains(row.localID) {
            entries.append(entry(from: row))
        }
        return entries.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
    }

    static func entry(from row: Store.EntryRow, matches: [Journal.Entry.Match]? = nil) -> Journal.Entry {
        Journal.Entry(
            local: row.localID, kind: Journal.Entry.Kind(rawValue: row.kind.rawValue) ?? .typed, text: row.text,
            createdAt: row.createdAt, day: row.day, delivery: delivery(of: row), matches: matches
        )
    }

    private static func delivery(of row: Store.EntryRow) -> Journal.Entry.Delivery {
        switch row.syncState {
        case .local: .waiting
        case .sending: .sending
        case .sent, .legacy, .unknown: .sent
        case .failed: .failed(failure(code: row.failureCode))
        }
    }

    /// The failure a stored code stands for; a code this build doesn't know is `.unknown`, which can be retried.
    static func failure(code: String?) -> Flows.Failure {
        code.flatMap(Backend.Failure.Kind.init(code:)).map { Backend.Failure($0).flowFailure } ?? Flows.Failure(.unknown)
    }
}
