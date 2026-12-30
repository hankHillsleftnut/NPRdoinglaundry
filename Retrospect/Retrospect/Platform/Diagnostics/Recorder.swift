import Foundation
import GRDB

extension Platform.Diagnostics {
    /// The append-only recorder: `record` takes a `Record`, stamps it with the
    /// time and keeps it in the ring for its kind (`Store.DiagnosticRow`).
    /// Writes are batched: a batch lands after `flushAfter`, or at once when
    /// it reaches `batchSize`, or when `flush()` is called (on the way to the
    /// background, before a report is built). Every write also trims each
    /// ring it touched to its cap and drops rows older than `retention`.
    ///
    /// Before sign-in there's no database yet: records wait in memory (the
    /// newest `pendingCap`) and land when `attach` is called. A write that
    /// fails is logged as a count and its batch dropped; recording never
    /// throws at its callers.
    actor Recorder: Sink {
        /// 7 days: the report's window (docs/team/flows/diagnostics.md).
        static let retention: TimeInterval = 7 * 24 * 60 * 60
        static let batchSize = 50
        static let shownKept = 4
        static let flushAfter: Duration = .seconds(2)
        /// The most records kept in memory while no database is attached:
        /// each ring's cap, so the first flush can fill every ring and no
        /// ring's wait evicts another's (`bounded`).
        static let pendingCap = Ring.allCases.map(\.cap).reduce(0, +)

        private var database: Store.LocalDatabase?
        private var pending: [Store.DiagnosticRow] = []
        /// Events not yet sent to `POST /v2/events` (contract 00 §5b), oldest first, in memory only. Apart from the
        /// rings, which "send a report" reads and nothing here changes. `Recorder+Unsent.swift` has the rest.
        var unsent: [Stamped<Event>] = []
        /// False while "help improve retro" is off: nothing waits to be sent.
        var keepsUnsent: Bool
        /// The pages shown lately, newest last, at most `Self.shownKept`: where "what's going on?" was opened from.
        /// In memory only, and emptied at sign-out.
        private(set) var shown: [Screen] = []
        /// Called each time another `gatherSize` events are waiting.
        var gathered: (@Sendable () -> Void)?
        private var scheduledFlush: Task<Void, Never>?
        private let now: @Sendable () -> Date
        private let clock: any Clock<Duration>
        private let log: any Platform.LogSink
        /// Moves on at every `detach`; read without waiting on the actor, so a request can note it as it starts.
        private let generationCounter = GenerationCounter()

        /// Which person's store records go to now (`Sink`). It moves on at sign-out (`detach`), not at sign-in:
        /// what happens between the two is the next person's sign-in.
        nonisolated var generation: Int {
            generationCounter.value
        }

        init(
            database: Store.LocalDatabase? = nil,
            now: @escaping @Sendable () -> Date = { Date() },
            clock: any Clock<Duration> = ContinuousClock(),
            log: any Platform.LogSink,
            keepsUnsent: Bool = true
        ) {
            self.keepsUnsent = keepsUnsent
            self.database = database
            self.now = now
            self.clock = clock
            self.log = log
        }

        /// Keeps `record`, stamped with now. Returns before anything is written.
        func record(_ record: Record) {
            let payload: Data
            do {
                payload = try Self.encode(record)
            } catch {
                log.record(.diagnosticsWriteFailed)
                return
            }
            let at = now()
            pending.append(Store.DiagnosticRow(id: nil, ring: record.ring, at: at, payload: payload))
            pending = Self.bounded(pending)
            if case let .event(event) = record {
                keepUnsent(event, at: at)
                if case let .screenShown(screen) = event, shown.last != screen {
                    shown = Array((shown + [screen]).suffix(Self.shownKept))
                }
            }
            if database == nil {
                return
            }
            if pending.count >= Self.batchSize {
                flush()
            } else {
                scheduleFlush()
            }
        }

        /// Keeps `record` only if no sign-out has happened since `generation` was read: a request that was in flight
        /// or waiting to retry when the last person signed out is dropped, never written into the next person's store.
        func record(_ record: Record, startedIn generation: Int) {
            guard generation == self.generation else { return }
            self.record(record)
        }

        /// The database to write to, once it's open: drops rows older than
        /// the window ("pruned on launch") and lands what was waiting.
        func attach(_ database: Store.LocalDatabase) {
            self.database = database
            do {
                try database.writer.write { try Store.DiagnosticRow.deleteOlder(than: cutoff, in: $0) }
            } catch {
                log.record(.diagnosticsWriteFailed)
            }
            flush()
        }

        /// Sign-out: lands what's waiting in this person's database, then
        /// forgets the database and anything still in memory, so nothing
        /// recorded before sign-out can reach the next person's rings.
        /// The authenticated lifecycle also erases the store on sign-out. This
        /// happens after detaching, so a later record cannot repopulate the store.
        func detach(erasingDatabase: Bool = false) {
            generationCounter.advance() // first: anything that started before now belongs to the person leaving
            let previousDatabase = database
            flush()
            pending = []
            unsent = [] // the person leaving takes their unsent events with them: never sent as the next person
            shown = []
            database = nil
            if erasingDatabase {
                do {
                    try previousDatabase?.erase()
                } catch {
                    log.record(.diagnosticsWriteFailed)
                }
            }
        }

        /// Writes everything waiting, in one transaction, and trims the rings
        /// it touched. Nothing happens without a database. If the write
        /// fails, it's logged and the batch goes back to the front of the
        /// queue (newest `pendingCap` kept) for the next flush.
        func flush() {
            scheduledFlush?.cancel()
            scheduledFlush = nil
            guard let database, !pending.isEmpty else { return }
            let batch = pending
            pending = []
            do {
                try database.writer.write { db in
                    for var row in batch {
                        try row.insert(db)
                    }
                    for ring in Set(batch.map(\.ring)) {
                        try Store.DiagnosticRow.trim(ring, in: db)
                    }
                    try Store.DiagnosticRow.deleteOlder(than: cutoff, in: db)
                }
            } catch {
                log.record(.diagnosticsWriteFailed)
                pending = Self.bounded(batch + pending)
            }
        }

        /// One ring's rows from the last 7 days, oldest first; what's still
        /// waiting in memory is flushed first. Empty without a database.
        func rows(in ring: Ring) throws -> [Store.DiagnosticRow] {
            flush()
            guard let database else { return [] }
            let cutoff = cutoff
            return try database.writer.read { try Store.DiagnosticRow.inRing(ring, since: cutoff).fetchAll($0) }
        }

        /// The page shown most lately that is not `page`: where the person was before they opened `page`.
        func lastShown(otherThan page: Screen) -> Screen? {
            shown.last { $0 != page }
        }

        /// A control that matters was used (an entry sent, a source connected, a sign-in begun): recorded on the
        /// page showing now, or on `fallback` when no page has been seen. The id only, never what was typed.
        func tapped(_ control: Control, fallback: Screen) {
            record(.event(.controlTapped(control, on: shown.last ?? fallback)))
        }

        /// Waits for a flush the delay scheduled, if one is scheduled. For tests.
        func waitForScheduledFlush() async {
            await scheduledFlush?.value
        }

        private var cutoff: Date {
            now().addingTimeInterval(-Self.retention)
        }

        private func scheduleFlush() {
            guard scheduledFlush == nil else { return }
            scheduledFlush = Task {
                try? await clock.sleep(for: Self.flushAfter)
                guard !Task.isCancelled else { return }
                flush()
            }
        }

        /// `rows` with each ring cut to its own cap, oldest first to go: a
        /// flood of one kind (events) never pushes out a rare one (a crash)
        /// while they wait in memory, the same rule as the rings on disk.
        static func bounded(_ rows: [Store.DiagnosticRow]) -> [Store.DiagnosticRow] {
            var over = Dictionary(uniqueKeysWithValues: Ring.allCases.map { ring in
                (ring, rows.count { $0.ring == ring } - ring.cap)
            })
            guard over.values.contains(where: { $0 > 0 }) else { return rows }
            return rows.filter { row in
                guard let excess = over[row.ring], excess > 0 else { return true }
                over[row.ring] = excess - 1
                return false
            }
        }

        /// The record's JSON (the report's shape), keys sorted.
        static func encode(_ record: Record) throws -> Data {
            switch record {
            case let .event(event): try Backend.Coding.encoder.encode(event)
            case let .request(request): try Backend.Coding.encoder.encode(request)
            case let .failure(failure): try Backend.Coding.encoder.encode(failure)
            case let .crash(crash): try Backend.Coding.encoder.encode(crash)
            }
        }

        /// A number any thread can read; only `detach` moves it on.
        private final class GenerationCounter: @unchecked Sendable {
            private let lock = NSLock()
            private var current = 0

            var value: Int {
                lock.withLock { current }
            }

            func advance() {
                lock.withLock { current += 1 }
            }
        }
    }
}
