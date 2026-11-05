//
//  OutboxSources.swift
//  CN.health: an on-phone source's connect and its day batches through the outbox, never lost. `source.connected`
//  is one row per source; each `source.batch` row stores its encoded body and its key when it is queued and the
//  sender replays them byte for byte (the door treats the same key with a different body as a second job). The
//  cursor (`source_cursors`) moves in the same transaction that queues a batch, so a day is queued once even
//  across a crash. Nothing here logs an item, a number, a day or a key.
//
import Foundation
import GRDB

extension Store {
    /// Where an on-phone source has got to. The row exists once the source is connected on this phone.
    struct SourceCursorRow: Codable, Equatable, FetchableRecord, PersistableRecord, Sendable {
        static let databaseTableName = "source_cursors"

        var sourceID: String
        /// The last completed day queued, `YYYY-MM-DD`.
        var lastDay: String
        var initialDone: Bool
        var updatedAt: Date

        enum CodingKeys: String, CodingKey {
            case sourceID = "source_id", lastDay = "last_day", initialDone = "initial_done", updatedAt = "updated_at"
        }

        static func databaseDateEncodingStrategy(for _: String) -> DatabaseDateEncodingStrategy {
            Store.Timestamp.encoding
        }

        static func databaseDateDecodingStrategy(for _: String) -> DatabaseDateDecodingStrategy {
            Store.Timestamp.decoding
        }
    }
}

extension Store.Outbox {
    /// The most items one batch carries (the door's 1...100).
    static let batchItemLimit = 100

    /// The `source.connected` row's id for a source: fixed, so queueing it twice stores one row.
    static func connectedID(_ sourceID: String) -> String {
        "source-connected-\(sourceID)"
    }

    /// A batch row's entity: the source, then the batch's key. `source.connected` is the source alone.
    static func batchEntity(_ sourceID: String, key: String) -> String {
        "\(sourceID)#\(key)"
    }

    /// The source a batch row belongs to.
    static func source(ofEntity entityID: String) -> String {
        String(entityID.split(separator: "#", maxSplits: 1).first ?? "")
    }

    /// Queues `source.connected` for `sourceID` and creates its cursor (`startingAfter`: the day before the first day
    /// that will be sent), in one transaction. One pending row per source: a row still pending or in flight stays; a
    /// delivered or refused one goes back in the queue. Returns whether a row was queued; false after `stop()`.
    @discardableResult
    func enqueueConnected(sourceID: String, startingAfter: String? = nil) throws -> Bool {
        guard !stopped else { return false }
        let queuedAt = now()
        let rowID = Self.connectedID(sourceID)
        let payload = try Backend.Coding.encoder.encode(Backend.Endpoints.MarkSourceConnected.Body())
        let queued = try database.writer.write { db -> Bool in
            if let startingAfter, try Store.SourceCursorRow.fetchOne(db, key: sourceID) == nil {
                try Store.SourceCursorRow(sourceID: sourceID, lastDay: startingAfter, initialDone: false, updatedAt: queuedAt).insert(db)
            }
            if let existing = try Store.OutboxRow.fetchOne(db, key: rowID) {
                guard existing.status == .dead || existing.status == .done else { return false }
                try db.execute(
                    sql: "UPDATE outbox SET status = ?, attempts = 0, last_error_code = NULL, next_attempt_at = ?, created_at = ? WHERE id = ?",
                    arguments: [
                        Store.OutboxStatus.pending.rawValue, Backend.Coding.timestamp(queuedAt), Backend.Coding.timestamp(queuedAt), rowID,
                    ]
                )
                return true
            }
            try Store.OutboxRow(
                id: rowID, operation: .sourceConnected, entityID: sourceID, payload: payload, attempts: 0,
                nextAttemptAt: queuedAt, status: .pending, lastErrorCode: nil, createdAt: queuedAt
            ).insert(db)
            return true
        }
        guard queued else { return false }
        log.record(.outbox(.enqueued(operation: .sourceConnected)))
        if started {
            Task { await drain(reason: .afterWrite) }
        }
        return true
    }

    /// Queues one `source.batch` (1...100 items) and moves the source's cursor to `cursorAfter`, in one transaction.
    /// Returns the batch's key, or nil when `stop()` has run or there are no items.
    @discardableResult
    func enqueueBatch(
        sourceID: String, runType: Backend.Endpoints.SendSourceBatch.RunType, items: [HealthItem], cursorBefore: String?, cursorAfter: String
    ) throws -> UUID? {
        let keys = try enqueueBatches(sourceID: sourceID, runType: runType, items: items, cursorBefore: cursorBefore, cursorAfter: cursorAfter)
        return keys.first
    }

    /// Queues `items` as one `source.batch` per 100 items (days in order), and moves the cursor to the last item's day
    /// (`cursorAfter` when given) in the same transaction. No items, or after `stop()`: nothing is written.
    @discardableResult
    func enqueueBatches(
        sourceID: String, runType: Backend.Endpoints.SendSourceBatch.RunType, items: [HealthItem], cursorBefore: String?, cursorAfter: String? = nil
    ) throws -> [UUID] {
        guard !stopped, !items.isEmpty, try !hasDeadSourceBatch(sourceID) else { return [] }
        let ordered = items.sorted { $0.day < $1.day }
        let queuedAt = now()
        let chunks = stride(from: 0, to: ordered.count, by: Self.batchItemLimit).map {
            Array(ordered[$0 ..< min($0 + Self.batchItemLimit, ordered.count)])
        }
        var before = cursorBefore
        var rows: [Store.OutboxRow] = []
        var keys: [UUID] = []
        for chunk in chunks {
            let after = chunk.last?.day ?? ""
            let key = UUID()
            let body = Backend.Endpoints.SendSourceBatch.Body(
                runType: runType, cursorBefore: before.map { .init(lastDay: $0) }, cursorAfter: .init(lastDay: after), items: chunk
            )
            let rowID = key.uuidString.lowercased()
            try rows.append(Store.OutboxRow(
                id: rowID, operation: .sourceBatch, entityID: Self.batchEntity(sourceID, key: rowID),
                payload: Backend.Coding.encoder.encode(body), attempts: 0, nextAttemptAt: queuedAt, status: .pending,
                lastErrorCode: nil, createdAt: queuedAt
            ))
            keys.append(key)
            before = after
        }
        let finalDay = cursorAfter ?? ordered.last?.day ?? ""
        try database.writer.write { db in
            for row in rows {
                try row.insert(db)
            }
            let initialDone = try runType == .initialBackfill || (Store.SourceCursorRow.fetchOne(db, key: sourceID)?.initialDone ?? false)
            try Store.SourceCursorRow(sourceID: sourceID, lastDay: finalDay, initialDone: initialDone, updatedAt: queuedAt).save(db)
        }
        for _ in rows {
            log.record(.outbox(.enqueued(operation: .sourceBatch)))
        }
        if started {
            Task { await drain(reason: .afterWrite) }
        }
        return keys
    }

    /// Where the source has got to on this phone; nil when it was never connected here.
    func sourceCursor(_ sourceID: String) throws -> Store.SourceCursorRow? {
        try database.writer.read { try Store.SourceCursorRow.fetchOne($0, key: sourceID) }
    }

    /// Moves the check time without queueing (a sync that found nothing new), so the 6-hour rule counts it.
    func touchSourceCursor(_ sourceID: String) throws {
        let touchedAt = now()
        try database.writer.write { db in
            guard var row = try Store.SourceCursorRow.fetchOne(db, key: sourceID) else { return }
            row.updatedAt = touchedAt
            try row.update(db)
        }
    }

    /// A permanent refusal holds the source until it can be repaired; never manufacture fresh keys for bad data.
    func hasDeadSourceBatch(_ sourceID: String) throws -> Bool {
        try database.writer.read { db in
            try Store.OutboxRow.filter(Column("operation") == Store.OutboxOperation.sourceBatch.rawValue)
                .filter(Column("status") == Store.OutboxStatus.dead.rawValue).fetchAll(db)
                .contains { Self.source(ofEntity: $0.entityID) == sourceID }
        }
    }

    /// Rewind in the same transaction as the refusal. The dead row caps automatic requeueing at zero.
    static func rewindSourceCursor(_ item: Store.OutboxRow, in db: GRDB.Database) throws {
        guard item.operation == .sourceBatch,
              let body = try? Backend.Coding.decoder.decode(Backend.Endpoints.SendSourceBatch.Body.self, from: item.payload),
              var cursor = try Store.SourceCursorRow.fetchOne(db, key: source(ofEntity: item.entityID)) else { return }
        let before: String?
        if let saved = body.cursorBefore?.lastDay {
            before = saved
        } else if let first = body.items.first?.day {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = .gmt
            formatter.dateFormat = "yyyy-MM-dd"
            before = formatter.date(from: first).map { formatter.string(from: $0.addingTimeInterval(-86400)) }
        } else {
            before = nil
        }
        if let before {
            cursor.lastDay = min(cursor.lastDay, before)
        }
        if body.runType == .initialBackfill {
            cursor.initialDone = false
        }
        try cursor.update(db)
    }

    /// A remote disconnect cancels queued work, without erasing its bodies. Only an explicit connect can restart it.
    static func disconnectSource(_ sourceID: String, in db: GRDB.Database) throws {
        _ = try Store.SourceCursorRow.deleteOne(db, key: sourceID)
        for var row in try Store.OutboxRow.fetchAll(db) where row.operation == .sourceBatch && source(ofEntity: row.entityID) == sourceID {
            row.status = .done
            try row.update(db)
        }
        if var connected = try Store.OutboxRow.fetchOne(db, key: connectedID(sourceID)) {
            connected.status = .dead
            try connected.update(db)
        }
    }

    /// Recheck after each awaited send: a refusal or disconnect may have cancelled this pass's remaining batches.
    func canSendSourceBatch(_ row: Store.OutboxRow) throws -> Bool {
        guard row.operation == .sourceBatch else { return true }
        return try !hasDeadSourceBatch(Self.source(ofEntity: row.entityID)) && database.writer.read {
            try Store.OutboxRow.fetchOne($0, key: row.id)?.status == .pending
        }
    }

    /// A batch waits until its connection is done, including when that connection was refused.
    static func waitsForConnected(_ row: Store.OutboxRow, among rows: [Store.OutboxRow]) -> Bool {
        guard row.operation == .sourceBatch else { return false }
        let source = Self.source(ofEntity: row.entityID)
        return rows.contains { $0.operation == .sourceConnected && $0.entityID == source && $0.status != .done }
    }

    /// The source's `source.connected` is due now (so this pass sends it, and the batch can follow in the next).
    static func connectIsDue(for batch: Store.OutboxRow, among rows: [Store.OutboxRow], cutoff: String) -> Bool {
        let source = Self.source(ofEntity: batch.entityID)
        return rows.contains {
            $0.operation == .sourceConnected && $0.entityID == source && $0.status == .pending && Backend.Coding.timestamp($0.nextAttemptAt) <= cutoff
        }
    }
}

extension Store.ClientSender {
    /// `source.connected` (`{ granted: true }` to the source's door) and `source.batch`.
    func sendSource(_ item: Store.OutboxRow) async throws -> Store.OutboxSendResult {
        if item.operation == .sourceBatch {
            return try await sendBatch(item)
        }
        _ = try await client.send(Backend.Endpoints.MarkSourceConnected(sourceID: item.entityID))
        return Store.OutboxSendResult()
    }

    /// `source.batch`: the stored bytes go out with the row's id as the key, byte for byte the same on every attempt.
    func sendBatch(_ item: Store.OutboxRow) async throws -> Store.OutboxSendResult {
        guard let key = UUID(uuidString: item.id) else { throw Backend.Failure(.invalidRequest) }
        let body: Backend.Endpoints.SendSourceBatch.Body
        do {
            body = try Backend.Coding.decoder.decode(Backend.Endpoints.SendSourceBatch.Body.self, from: item.payload)
        } catch {
            throw Backend.Failure(.invalidRequest)
        }
        let sourceID = Store.Outbox.source(ofEntity: item.entityID)
        // Batches revive a disconnected server row. Check before uploading, even for work queued on an earlier launch.
        let listed = try await client.send(Backend.Endpoints.GetSources())
        guard let source = listed.sources.first(where: { $0.id == sourceID }) else { throw Backend.Failure(.notFound) }
        guard source.status == .connected || source.status == .syncing else {
            if source.status == .notConnected {
                return Store.OutboxSendResult(disconnectedSourceID: sourceID)
            }
            throw Backend.Failure(.upstreamUnavailable)
        }
        let result = try await client.send(Backend.Endpoints.SendSourceBatch(sourceID: sourceID, key: key, body: body))
        return Store.OutboxSendResult(disconnectedSourceID: result.source.status == .notConnected ? sourceID : nil)
    }
}
