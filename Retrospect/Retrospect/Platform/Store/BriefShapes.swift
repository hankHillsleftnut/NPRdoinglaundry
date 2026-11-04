import Foundation
import GRDB

extension Store {
    /// Brief shape memory on this person's phone. Never sent or logged; erased with the database.
    actor BriefShapes: Flows.BriefShapeStore {
        private let database: LocalDatabase
        private let now: @Sendable () -> Date
        private var closed = false
        private static let retainedBriefs = 14

        init(database: LocalDatabase, now: @escaping @Sendable () -> Date = Date.init) {
            self.database = database
            self.now = now
        }

        func record(for briefID: String) -> Flows.BriefShapeRecord? {
            guard !closed else { return nil }
            return try? database.writer.read { try Self.read(briefID, in: $0) }
        }

        func note(_ event: Flows.BriefShapeRecord.Event, briefID: String) {
            guard !closed else { return }
            let time = now()
            // Read, reduce, write and prune together: no partial note or late write across close.
            try? database.writer.write { db in
                let record = try (Self.read(briefID, in: db) ?? .fresh(briefID: briefID, at: time)).applying(event, at: time)
                try db.execute(sql: """
                INSERT OR REPLACE INTO brief_shapes
                    (brief_id, first_seen_at, looks, started_at, position_seconds, duration_seconds, done_at)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """, arguments: [
                    record.briefID, Backend.Coding.timestamp(record.firstSeenAt), record.looks,
                    record.startedAt.map(Backend.Coding.timestamp), record.positionSeconds, record.durationSeconds,
                    record.doneAt.map(Backend.Coding.timestamp),
                ])
                try db.execute(sql: """
                DELETE FROM brief_shapes WHERE brief_id NOT IN (
                    SELECT brief_id FROM brief_shapes ORDER BY first_seen_at DESC, rowid DESC LIMIT ?
                )
                """, arguments: [Self.retainedBriefs])
            }
        }

        func close() {
            closed = true
        }

        private static func read(_ briefID: String, in db: GRDB.Database) throws -> Flows.BriefShapeRecord? {
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM brief_shapes WHERE brief_id = ?", arguments: [briefID]),
                  let firstSeenAt = Timestamp.date(row["first_seen_at"]) else { return nil }
            let started: String? = row["started_at"]
            let done: String? = row["done_at"]
            return Flows.BriefShapeRecord(
                briefID: row["brief_id"], firstSeenAt: firstSeenAt, looks: row["looks"],
                startedAt: started.flatMap(Timestamp.date), positionSeconds: row["position_seconds"],
                durationSeconds: row["duration_seconds"], doneAt: done.flatMap(Timestamp.date)
            )
        }
    }
}
