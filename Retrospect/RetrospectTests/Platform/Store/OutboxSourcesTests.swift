import Foundation
import GRDB
@testable import Retrospect
import Testing

/// CN.health: a source's connect and day batches through the outbox. Bodies and keys are fixed when queued, the
/// cursor moves in the queueing transaction, `source.connected` goes before a source's batches, and a dead batch
/// rewinds the cursor and holds the source without an automatic requeue loop.
@Suite(.timeLimit(.minutes(1)))
struct OutboxSourcesTests {
    private final class Now: @unchecked Sendable {
        private let lock = NSLock()
        private var date = Date(timeIntervalSince1970: 1_793_620_800) // 2026-11-02T12:00:00Z

        var value: Date {
            lock.withLock { date }
        }

        func advance(seconds: TimeInterval) {
            lock.withLock { date = date.addingTimeInterval(seconds) }
        }
    }

    private let database: Store.LocalDatabase
    private let recorder = Platform.Log.Recorder()
    private let sender = ScriptedSender()
    private let now = Now()

    init() throws {
        database = try Store.LocalDatabase.inMemory()
    }

    private func outbox(sender: (any Store.OutboxSending)? = nil) -> Store.Outbox {
        let now = now
        return Store.Outbox(
            database: database, sender: sender ?? self.sender, now: { now.value }, timeZone: { .gmt }, jitter: { $0 }, pick: { _ in 0 },
            sleep: { _ in try await Task.sleep(for: .seconds(3600)) }, log: recorder
        )
    }

    private func items(_ days: [String]) -> [HealthItem] {
        days.map(ScriptedHealth.item)
    }

    private func rows() throws -> [Store.OutboxRow] {
        try database.writer.read { try Store.OutboxRow.order(Column("created_at"), Column.rowID).fetchAll($0) }
    }

    @Test("source.connected is one row per source and coalesces while it is pending")
    func connectedCoalesces() async throws {
        let outbox = outbox()
        #expect(try await outbox.enqueueConnected(sourceID: "healthkit", startingAfter: "2026-10-20"))
        #expect(try await outbox.enqueueConnected(sourceID: "healthkit") == false)
        let queued = try rows()
        #expect(queued.map(\.operation) == [.sourceConnected] && queued[0].entityID == "healthkit")
        let cursor = try #require(try await outbox.sourceCursor("healthkit"))
        #expect(cursor.lastDay == "2026-10-20" && !cursor.initialDone)
    }

    @Test("a batch stores its encoded body and a fresh key, and the cursor moves in the same write")
    func aBatchIsFixedWhenQueued() async throws {
        let outbox = outbox()
        let key = try #require(try await outbox.enqueueBatch(
            sourceID: "healthkit", runType: .initialBackfill, items: items(["2026-11-01", "2026-11-02"]), cursorBefore: nil, cursorAfter: "2026-11-02"
        ))
        let row = try #require(try rows().first)
        #expect(row.operation == .sourceBatch && row.id == key.uuidString.lowercased())
        #expect(Store.Outbox.source(ofEntity: row.entityID) == "healthkit")
        let body = try Backend.Coding.decoder.decode(Backend.Endpoints.SendSourceBatch.Body.self, from: row.payload)
        #expect(body.runType == .initialBackfill && body.items.count == 2 && body.cursorAfter?.lastDay == "2026-11-02")
        #expect(try Backend.Coding.encoder.encode(body) == row.payload, "re-encoding the stored body makes the same bytes")
        let cursor = try #require(try await outbox.sourceCursor("healthkit"))
        #expect(cursor.lastDay == "2026-11-02" && cursor.initialDone)
    }

    @Test("130 items split into batches of at most 100, in day order, with the cursor on the last day")
    func aBigRunSplits() async throws {
        let outbox = outbox()
        let all = (0 ..< 130).map { index -> String in
            let date = Date(timeIntervalSince1970: 1_767_225_600 + Double(index) * 86400)
            return ScriptedHealth.key(date)
        }
        let keys = try await outbox.enqueueBatches(sourceID: "healthkit", runType: .initialBackfill, items: items(all.reversed()), cursorBefore: nil)
        #expect(keys.count == 2)
        let bodies = try rows().map { try Backend.Coding.decoder.decode(Backend.Endpoints.SendSourceBatch.Body.self, from: $0.payload) }
        #expect(bodies.map(\.items.count) == [100, 30])
        #expect(bodies[0].items.first?.day == all.first && bodies[1].items.last?.day == all.last)
        #expect(bodies[1].cursorBefore?.lastDay == bodies[0].cursorAfter?.lastDay)
        #expect(try await outbox.sourceCursor("healthkit")?.lastDay == all.last)
    }

    @Test("no items queues nothing and does not mark the first run done")
    func noItemsQueuesNothing() async throws {
        let outbox = outbox()
        try await outbox.enqueueConnected(sourceID: "healthkit", startingAfter: "2026-10-20")
        let keys = try await outbox.enqueueBatches(sourceID: "healthkit", runType: .initialBackfill, items: [], cursorBefore: nil)
        #expect(try keys.isEmpty && (rows().count) == 1)
        #expect(try await outbox.sourceCursor("healthkit")?.initialDone == false)
    }

    @Test("connected is sent before the batch even when it fails first, and the batch goes after it lands")
    func connectedGoesFirst() async throws {
        let outbox = outbox()
        try await outbox.enqueueConnected(sourceID: "healthkit", startingAfter: "2026-10-31")
        let key = try #require(try await outbox.enqueueBatch(
            sourceID: "healthkit", runType: .initialBackfill, items: items(["2026-11-01"]), cursorBefore: nil, cursorAfter: "2026-11-01"
        )).uuidString.lowercased()
        sender.script(Store.Outbox.connectedID("healthkit"), [.failure(Backend.Failure(.upstreamUnavailable))])
        await outbox.drain(reason: .manual)
        #expect(sender.sends.map(\.id) == [Store.Outbox.connectedID("healthkit")], "the batch waits for connected")
        now.advance(seconds: 3600)
        await outbox.drain(reason: .retryTimer)
        #expect(sender.sends.map(\.id) == [Store.Outbox.connectedID("healthkit"), Store.Outbox.connectedID("healthkit"), key])
    }

    @Test("Health connect barriers coexist with ordered feedback behind a refused verdict")
    func sourceBarriersAndFeedbackOrderingCoexist() async throws {
        let outbox = outbox()
        try await outbox.enqueueConnected(sourceID: "healthkit")
        let connected = Store.Outbox.connectedID("healthkit")
        let batch = try #require(try await outbox.enqueueBatch(
            sourceID: "healthkit", runType: .initialBackfill, items: items(["2026-11-01"]), cursorBefore: nil, cursorAfter: "2026-11-01"
        )).uuidString.lowercased()
        let first = try await outbox.enqueueEpisodeFeedback(episodeID: "ep1", verdict: .more).uuidString.lowercased()
        let second = try await outbox.enqueueEpisodeFeedback(episodeID: "ep1", verdict: .less).uuidString.lowercased()
        let third = try await outbox.enqueueEpisodeFeedback(episodeID: "ep1", verdict: .more).uuidString.lowercased()
        sender.script(connected, [.failure(Backend.Failure(.upstreamUnavailable))])
        sender.script(first, [.failure(Backend.Failure(.transport)), .failure(Backend.Failure(.notFound))])

        await outbox.drain(reason: .manual)
        #expect(sender.sends.map(\.id) == [connected, first], "both pending barriers hold their later rows")
        #expect(try rows().allSatisfy { $0.status == .pending })

        now.advance(seconds: 3600)
        await outbox.drain(reason: .retryTimer)
        let sourceKeys = Set([connected, batch])
        #expect(sender.sends.map(\.id).filter { sourceKeys.contains($0) } == [connected, connected, batch])
        #expect(sender.sends.map(\.id).filter { !sourceKeys.contains($0) } == [first, first, second, third])
        let stored = try rows()
        #expect(stored.first { $0.id == first }?.status == .dead)
        #expect(stored.filter { $0.id != first }.allSatisfy { $0.status == .done })
    }

    @Test("the batch body and key are the same on every attempt, across a kill and reopen")
    func bytesNeverChange() async throws {
        let first = outbox()
        let key = try #require(try await first.enqueueBatch(
            sourceID: "healthkit", runType: .incrementalSync, items: items(["2026-11-02"]), cursorBefore: "2026-11-01", cursorAfter: "2026-11-02"
        )).uuidString.lowercased()
        sender.script(key, [.failure(Backend.Failure(.upstreamUnavailable)), .failure(Backend.Failure(.internal))])
        await first.drain(reason: .manual)
        now.advance(seconds: 3600)
        await first.drain(reason: .retryTimer)
        // the app is killed; a new outbox opens the same store
        let reopened = outbox()
        now.advance(seconds: 3600)
        await reopened.drain(reason: .retryTimer)
        let sends = sender.sends.filter { $0.id == key }
        #expect(sends.count == 3)
        #expect(Set(sends.map(\.payload)).count == 1, "one body, byte for byte")
        #expect(try rows().first?.status == .done)
    }

    @Test("offline keeps the rows and sends them once online")
    func offlineKeepsRows() async throws {
        let outbox = outbox()
        try await outbox.enqueueConnected(sourceID: "healthkit")
        sender.script(Store.Outbox.connectedID("healthkit"), [.failure(Backend.Failure(.offline))])
        await outbox.drain(reason: .manual)
        #expect(try rows().first?.status == .pending)
        await outbox.drain(reason: .reachability)
        #expect(try rows().first?.status == .done)
    }

    @Test("a refused batch is dead, counted, never retried, and the cursor rewinds", arguments: [
        Backend.Failure.Kind.invalidRequest, .idempotencyMismatch,
    ])
    func aDeadBatchStaysDead(code: Backend.Failure.Kind) async throws {
        let outbox = outbox()
        let key = try #require(try await outbox.enqueueBatch(
            sourceID: "healthkit", runType: .incrementalSync, items: items(["2026-11-02"]), cursorBefore: "2026-11-01", cursorAfter: "2026-11-02"
        )).uuidString.lowercased()
        sender.script(key, [.failure(Backend.Failure(code))])
        await outbox.drain(reason: .manual)
        #expect(try rows().first?.status == .dead)
        #expect(try rows().first?.lastErrorCode == code.storedCode.rawValue)
        now.advance(seconds: Store.Outbox.crashedSendAfter + 1)
        await outbox.drain(reason: .retryTimer)
        #expect(try rows().first?.status == .dead)
        #expect(sender.sends.filter { $0.id == key }.count == 1, "a dead row is not sent again")
        #expect(try await outbox.sourceCursor("healthkit")?.lastDay == "2026-11-01")
        #expect(try await outbox.enqueueBatches(
            sourceID: "healthkit", runType: .incrementalSync, items: items(["2026-11-02"]), cursorBefore: "2026-11-01"
        ).isEmpty, "a permanent refusal cannot create an automatic requeue loop")
        #expect(recorder.events.contains(.outbox(.drained(sent: 0, failed: 1))))
    }

    @Test("after stop() nothing is written; two stores never share a cursor")
    func stoppedWritesNothing() async throws {
        let outbox = outbox()
        await outbox.stop()
        #expect(try await outbox.enqueueConnected(sourceID: "healthkit", startingAfter: "2026-10-20") == false)
        #expect(try await outbox.enqueueBatches(sourceID: "healthkit", runType: .initialBackfill, items: items(["2026-11-01"]), cursorBefore: nil).isEmpty)
        let noRows = try await rows().isEmpty
        let noCursor = try await outbox.sourceCursor("healthkit") == nil
        #expect(noRows && noCursor)

        let other = try Store.LocalDatabase.inMemory()
        let second = Store.Outbox(database: other, sender: sender, now: { Date(timeIntervalSince1970: 1_793_620_800) }, log: recorder)
        try await second.enqueueConnected(sourceID: "healthkit", startingAfter: "2026-10-20")
        let secondHasOne = try await second.sourceCursor("healthkit") != nil
        let firstHasNone = try await self.outbox().sourceCursor("healthkit") == nil
        #expect(secondHasOne && firstHasNone)
    }

    @Test("the new tables and operations are in the schema, and the rule that holds a batch is exact")
    func theRuleIsExact() {
        let connected = Store.OutboxRow(
            id: "c", operation: .sourceConnected, entityID: "healthkit", payload: Data(), attempts: 0, nextAttemptAt: .now, status: .pending,
            lastErrorCode: nil, createdAt: .now
        )
        let batch = Store.OutboxRow(
            id: "b", operation: .sourceBatch, entityID: "healthkit#b", payload: Data(), attempts: 0, nextAttemptAt: .now, status: .pending,
            lastErrorCode: nil, createdAt: .now
        )
        #expect(Store.Outbox.waitsForConnected(batch, among: [connected, batch]))
        var dead = connected
        dead.status = .dead
        #expect(Store.Outbox.waitsForConnected(batch, among: [dead, batch]))
        #expect(!Store.Outbox.waitsForConnected(connected, among: [connected, batch]))
        #expect(Store.OutboxOperation(rawValue: "source.connected") == .sourceConnected && Store.OutboxOperation(rawValue: "source.batch") == .sourceBatch)
    }

    @Test("transient source failures survive the attempt cap", arguments: [Store.OutboxOperation.sourceConnected, .sourceBatch])
    func sourceRetriesAreDurable(operation: Store.OutboxOperation) {
        #expect(Store.Outbox.keepsRetrying(operation))
        #expect(Store.Outbox.outcome(of: Backend.Failure(.notFound), operation: operation) == .retry)
    }

    @Test("source rows keep their bytes beyond the normal retry limit", arguments: [
        (Store.OutboxOperation.sourceConnected, Backend.Failure.Kind.upstreamUnavailable),
        (.sourceConnected, .notFound), (.sourceBatch, .upstreamUnavailable), (.sourceBatch, .notFound),
    ])
    func sourceRowsSurviveOutage(operation: Store.OutboxOperation, code: Backend.Failure.Kind) async throws {
        let outbox = outbox()
        let rowID: String
        if operation == .sourceConnected {
            try await outbox.enqueueConnected(sourceID: "healthkit")
            rowID = Store.Outbox.connectedID("healthkit")
        } else {
            rowID = try #require(try await outbox.enqueueBatch(
                sourceID: "healthkit", runType: .initialBackfill, items: items(["2026-11-01"]),
                cursorBefore: "2026-10-31", cursorAfter: "2026-11-01"
            )).uuidString.lowercased()
        }
        let payload = try #require(rows().first?.payload)
        sender.script(rowID, Array(repeating: .failure(Backend.Failure(code)), count: Store.Outbox.attemptLimit + 1))
        for _ in 0 ... Store.Outbox.attemptLimit {
            await outbox.drain(reason: .manual)
            #expect(try rows().first?.status == .pending)
            now.advance(seconds: 3600)
        }
        await outbox.drain(reason: .manual)
        #expect(try rows().first?.status == .done)
        #expect(sender.sends.count == Store.Outbox.attemptLimit + 2)
        #expect(sender.sends.allSatisfy { $0.payload == payload && $0.id == rowID })
    }

    @Test("a refused connect holds batches until a successful reconnect")
    func refusedConnectHoldsBatches() async throws {
        let outbox = outbox()
        try await outbox.enqueueConnected(sourceID: "healthkit", startingAfter: "2026-10-31")
        try await outbox.enqueueBatches(sourceID: "healthkit", runType: .initialBackfill, items: items(["2026-11-01"]), cursorBefore: nil)
        sender.script(Store.Outbox.connectedID("healthkit"), [.failure(Backend.Failure(.invalidRequest))])
        await outbox.drain(reason: .manual)
        #expect(sender.sends.count == 1)
        #expect(try rows().last?.status == .pending)
        try await outbox.enqueueConnected(sourceID: "healthkit")
        await outbox.drain(reason: .manual)
        #expect(try rows().allSatisfy { $0.status == .done })
    }

    @Test("a refused initial batch rewinds before its first day and holds later queued batches")
    func refusedInitialBatchHoldsLaterDays() async throws {
        let outbox = outbox()
        let first = try #require(try await outbox.enqueueBatch(
            sourceID: "healthkit", runType: .initialBackfill, items: items(["2026-11-01"]),
            cursorBefore: nil, cursorAfter: "2026-11-01"
        )).uuidString.lowercased()
        try await outbox.enqueueBatch(
            sourceID: "healthkit",
            runType: .incrementalSync,
            items: items(["2026-11-02"]),
            cursorBefore: "2026-11-01",
            cursorAfter: "2026-11-02"
        )
        sender.script(first, [.failure(Backend.Failure(.invalidRequest))])
        await outbox.drain(reason: .manual)
        #expect(sender.sends.map(\.id) == [first])
        #expect(try rows().map(\.status) == [.dead, .pending])
        let cursor = try #require(try await outbox.sourceCursor("healthkit"))
        #expect(cursor.lastDay == "2026-10-31" && !cursor.initialDone)
        now.advance(seconds: 86400)
        await outbox.drain(reason: .manual)
        #expect(sender.sends.count == 1)
    }
}
