import Foundation
import GRDB

extension Platform {
    /// Where the app reads and writes what it keeps: each repository is the store plus the
    /// network for one area, so a screen's data never touches GRDB or the client directly.
    enum Repositories {}
}

extension Platform.Repositories {
    /// The journal's reads (PL3.1a: today). The store comes first; the server refreshes it.
    actor Journal {
        private let database: Store.LocalDatabase
        private let client: any Backend.Sending
        private let now: @Sendable () -> Date
        private let timeZone: @Sendable () -> TimeZone

        init(
            database: Store.LocalDatabase,
            client: any Backend.Sending,
            now: @escaping @Sendable () -> Date = { Date() },
            timeZone: @escaping @Sendable () -> TimeZone = { .current }
        ) {
            self.database = database
            self.client = client
            self.now = now
            self.timeZone = timeZone
        }

        private(set) var closed = false

        /// The person signed out: nothing a fetch brings back is written from now on, even one that was already
        /// past its checks. Closing and writing are both this actor's, so they cannot interleave.
        func close() {
            closed = true
        }

        /// Keeps a fetched document, unless the store is closed. Synchronous on purpose: no suspension between the check and the write.
        private func keep(_ document: Store.CachedDocument) {
            guard !closed else { return }
            try? database.writer.write { try document.save($0) }
        }

        /// The person's local day now, the same zone the client reports as `X-Time-Zone`.
        func localDay() -> String {
            Store.Outbox.day(of: now(), in: timeZone())
        }

        private static func todayKey(_ day: String) -> String {
            "entries.today.\(day)"
        }

        /// What the last fetch of `day` left in the store; nil when nothing was kept.
        func cachedToday(day: String) -> [Flows.Journal.Entry]? {
            let key = Self.todayKey(day)
            guard let document = try? database.writer.read({ try Store.CachedDocument.fetchOne($0, key: key) }) else { return nil }
            return (try? Backend.Coding.decoder.decode([Flows.Journal.Entry].self, from: document.body)).map(withoutForgotten)
        }

        /// Asks the server for today's entries and keeps them for next time. A fetch that
        /// finishes after the task was cancelled (sign-out) writes nothing.
        func refreshToday(day: String) async throws -> [Flows.Journal.Entry] {
            let fetched = try await client.send(Backend.Endpoints.EntriesToday())
            guard !Task.isCancelled else { throw CancellationError() }
            // an entry deleted while this was on its way stays gone (the list was asked for before the delete)
            let today = Backend.Endpoints.EntriesToday.Today(date: fetched.date, entries: withoutForgotten(fetched.entries))
            // The cache is keyed by the local day it was asked on; the server's own date is the same day.
            let document = try Store.CachedDocument(
                key: Self.todayKey(day), body: Backend.Coding.encoder.encode(today.entries), fetchedAt: now(), etag: nil
            )
            keep(document)
            return today.entries
        }

        /// What the last fetch of the brief left in the store; nil when nothing was kept.
        func cachedBrief() -> Backend.Endpoints.BriefLatest.Latest? {
            guard let document = try? database.writer.read({ try Store.CachedDocument.fetchOne($0, key: "brief.latest") }) else { return nil }
            return try? Backend.Coding.decoder.decode(Backend.Endpoints.BriefLatest.Latest.self, from: document.body)
        }

        /// Asks the server for the latest brief and keeps the whole answer for next time.
        func refreshBrief() async throws -> Backend.Endpoints.BriefLatest.Latest {
            let latest = try await client.send(Backend.Endpoints.BriefLatest())
            guard !Task.isCancelled else { throw CancellationError() }
            let document = try Store.CachedDocument(
                key: "brief.latest", body: Backend.Coding.encoder.encode(latest), fetchedAt: now(), etag: nil
            )
            keep(document)
            return latest
        }

        /// One brief by id, any day's (`GET /v2/briefs/:id`; the podcasts lead opens it). Never kept: its audio
        /// link is signed and short-lived.
        func brief(id: String) async throws -> Flows.Journal.Brief {
            try await client.send(Backend.Endpoints.BriefByID(id: id)).brief
        }

        /// What the last fetch of the guesses left in the store; nil when nothing was kept.
        func cachedGuesses() -> [Flows.Journal.Guess]? {
            guard let document = try? database.writer.read({ try Store.CachedDocument.fetchOne($0, key: "guesses") }) else { return nil }
            return try? Backend.Coding.decoder.decode([Flows.Journal.Guess].self, from: document.body)
        }

        /// The guesses on offer, kept for next time. While the server isn't speaking the list is empty and so is the kept one.
        func refreshGuesses() async throws -> [Flows.Journal.Guess] {
            let listed = try await client.send(Backend.Endpoints.GuessesList())
            guard !Task.isCancelled else { throw CancellationError() }
            let guesses = listed.speaking ? listed.guesses : []
            let document = try Store.CachedDocument(
                key: "guesses", body: Backend.Coding.encoder.encode(guesses), fetchedAt: now(), etag: nil
            )
            keep(document)
            return guesses
        }

        /// Answers still waiting to be sent (queued, or in flight), by guess; the newest of a guess's wins.
        func queuedAnswers() -> [String: Flows.Journal.GuessVerdict] {
            let rows = (try? database.writer.read { db in
                try Store.OutboxRow.fetchAll(
                    db,
                    sql: "SELECT * FROM outbox WHERE operation = ? AND status IN (?, ?) ORDER BY created_at, rowid",
                    arguments: [Store.OutboxOperation.guessAnswer.rawValue, Store.OutboxStatus.pending.rawValue, Store.OutboxStatus.inFlight.rawValue]
                )
            }) ?? []
            var answers: [String: Flows.Journal.GuessVerdict] = [:]
            for row in rows {
                if let body = try? Backend.Coding.decoder.decode(Backend.Endpoints.AnswerGuess.Body.self, from: row.payload) {
                    answers[row.entityID] = body.verdict
                }
            }
            return answers
        }

        /// One page of the drawer, from the server.
        func listEntries(cursor: String?, search: String?) async throws -> Backend.Endpoints.EntriesList.Listed {
            let listed = try await client.send(Backend.Endpoints.EntriesList(cursor: cursor, search: search))
            return Backend.Endpoints.EntriesList.Listed(entries: withoutForgotten(listed.entries), nextCursor: listed.nextCursor)
        }

        func fetchEntry(id: String) async throws -> Flows.Journal.Entry {
            try await client.send(Backend.Endpoints.EntryByID(id: id)).entry
        }

        /// What the server answered when asked to forget one entry.
        enum Forgotten: Sendable, Equatable {
            /// The entry is gone (the server said so, or said the contract's `not_found`).
            case gone
            /// The answer was lost on the way (a timeout or a broken connection) and the server may have acted.
            case unsure(Backend.Failure)
            /// The server refused or could not reach the brain: nothing was deleted.
            case refused(Backend.Failure)
        }

        /// Asks the server to forget one entry (`DELETE /v2/entries/:id`). Only the contract's own `not_found` counts
        /// as gone: a bare 404 from somewhere else says nothing about the entry.
        func deleteEntry(id: String) async -> Forgotten {
            do {
                return try await client.send(Backend.Endpoints.DeleteEntry(id: id)).deleted
                    ? .gone : .refused(Backend.Failure(.decoding))
            } catch let failure as Backend.Failure {
                if Self.isContractNotFound(failure) {
                    return .gone
                }
                switch failure.kind {
                case .timedOut, .transport, .upstreamTimeout, .offline, .decoding: return .unsure(failure)
                default: return .refused(failure)
                }
            } catch {
                return .refused(Backend.Failure(.transport))
            }
        }

        /// After a delete whose answer was lost: whether the server still has the entry. True only on the contract's
        /// `not_found` for a GET by the server's id; any other answer (the entry, a failure) is "not known to be gone".
        func isGone(serverID: String) async -> Bool {
            do {
                _ = try await client.send(Backend.Endpoints.EntryByID(id: serverID))
                return false
            } catch let failure as Backend.Failure {
                return Self.isContractNotFound(failure)
            } catch {
                return false
            }
        }

        private static func isContractNotFound(_ failure: Backend.Failure) -> Bool {
            failure.kind == .notFound && failure.contractCode == "not_found"
        }

        /// Entries the person has deleted in this session: never shown again from a list that was already on its way.
        private var forgotten: Set<String> = []

        private func withoutForgotten(_ entries: [Flows.Journal.Entry]) -> [Flows.Journal.Entry] {
            forgotten.isEmpty ? entries : entries.filter { entry in
                !forgotten.contains(entry.id) && !(entry.serverId.map(forgotten.contains) ?? false)
                    && !(entry.clientEntryId.map(forgotten.contains) ?? false)
            }
        }

        /// Takes a deleted entry off the phone in one transaction: its row, the outbox row that sent it (which still
        /// holds its words), and its place in every kept copy of a day's list, so the next launch, an offline drawer
        /// or a late list never shows it. Throws when the write fails, so the caller doesn't call it deleted. Nothing is
        /// written once the store is closed. `localID` is the id the app sent it under, if the entry has one.
        func removeRow(serverID: String, localID: String?) throws {
            guard !closed else {
                forget(serverID: serverID, localID: localID)
                return
            }
            try database.writer.write { db in
                try db.execute(
                    // every local copy of the server's entry, whatever its origin; by the app's own id only a sent row
                    sql: "DELETE FROM entries WHERE server_id = ? OR (origin = ? AND sync_state = ? AND local_id = ?)",
                    arguments: [serverID, Store.Origin.new.rawValue, Store.SyncState.sent.rawValue, localID ?? serverID]
                )
                if let localID {
                    try db.execute(
                        sql: "DELETE FROM outbox WHERE operation = ? AND entity_id = ?",
                        arguments: [Store.OutboxOperation.entryCreate.rawValue, localID]
                    )
                }
                for document in try Store.CachedDocument.fetchAll(db, sql: "SELECT * FROM cached_documents WHERE key LIKE 'entries.today.%'") {
                    guard let kept = try? Backend.Coding.decoder.decode([Flows.Journal.Entry].self, from: document.body) else { continue }
                    let rest = kept.filter { !Self.is($0, serverID: serverID, localID: localID) }
                    guard rest.count != kept.count else { continue }
                    var changed = document
                    changed.body = try Backend.Coding.encoder.encode(rest)
                    try changed.save(db)
                }
            }
            // only once the write held: a failed one leaves the entry readable here (an offline drawer) for the retry
            forget(serverID: serverID, localID: localID)
        }

        private func forget(serverID: String, localID: String?) {
            forgotten.insert(serverID)
            if let localID {
                forgotten.insert(localID)
            }
        }

        /// Whether `entry` is the one deleted, by the server's id or by the id the app sent it under.
        private static func `is`(_ entry: Flows.Journal.Entry, serverID: String, localID: String?) -> Bool {
            entry.serverId == serverID || entry.id == serverID || localID.map { entry.clientEntryId == $0 || entry.id == $0 } == true
        }

        /// What this phone holds that the server may not: entries written here and not yet sent, or refused,
        /// from every day, newest first.
        func phoneOnlyRows() -> [Store.EntryRow] {
            (try? database.writer.read { db in
                try Store.EntryRow.fetchAll(
                    db,
                    sql: "SELECT * FROM entries WHERE origin = ? AND sync_state IN (?, ?, ?) ORDER BY created_at DESC, rowid DESC",
                    arguments: [Store.Origin.new.rawValue, Store.SyncState.local.rawValue, Store.SyncState.sending.rawValue, Store.SyncState.failed.rawValue]
                )
            }) ?? []
        }

        /// The row written here for `id` (its own id, or the server's), if any.
        func row(id: String) -> Store.EntryRow? {
            try? database.writer.read { db in
                try Store.EntryRow.fetchOne(
                    db,
                    sql: "SELECT * FROM entries WHERE origin = ? AND (local_id = ? OR server_id = ?)",
                    arguments: [Store.Origin.new.rawValue, id, id]
                )
            }
        }

        /// The entries written in this app for `day`, now and after every change, oldest first.
        nonisolated func rows(day: String) -> AsyncStream<[Store.EntryRow]> {
            let observation = ValueObservation.tracking { db in
                try Store.EntryRow
                    .filter(Column(Store.EntryRow.CodingKeys.origin) == Store.Origin.new.rawValue)
                    .filter(Column(Store.EntryRow.CodingKeys.day) == day)
                    .order(Column(Store.EntryRow.CodingKeys.createdAt), Column("rowid"))
                    .fetchAll(db)
            }
            .removeDuplicates()
            let writer = database.writer
            return AsyncStream { continuation in
                let cancellable = observation.start(
                    in: writer,
                    scheduling: .async(onQueue: DispatchQueue(label: "com.shauryanarang.Retrospect.journal.rows")),
                    onError: { _ in continuation.finish() },
                    onChange: { continuation.yield($0) }
                )
                continuation.onTermination = { _ in cancellable.cancel() }
            }
        }
    }
}
