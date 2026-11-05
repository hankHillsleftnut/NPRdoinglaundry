import Foundation
import GRDB
@testable import Retrospect
import Testing

/// CN.health: connect and sync over a scripted Health, a real outbox on an in-memory store, and the client sender over
/// a scripted backend, so the drained requests are the ones the door sees.
@Suite(.timeLimit(.minutes(1)))
struct HealthConnectorTests {
    private final class Now: @unchecked Sendable {
        private let lock = NSLock()
        private var date = Date(timeIntervalSince1970: 1_793_707_200) // 2026-11-03T12:00:00Z

        var value: Date {
            lock.withLock { date }
        }

        func advance(seconds: TimeInterval) {
            lock.withLock { date = date.addingTimeInterval(seconds) }
        }
    }

    private let database: Store.LocalDatabase
    private let recorder = Platform.Log.Recorder()
    private let backend = ScriptedBackend()
    private let now = Now()
    private let health = ScriptedHealth()
    private let outbox: Store.Outbox
    private let connector: HealthConnector
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    init() throws {
        database = try Store.LocalDatabase.inMemory()
        let now = now
        outbox = Store.Outbox(
            database: database, sender: Store.ClientSender(client: backend), now: { now.value }, timeZone: { .gmt }, jitter: { $0 },
            pick: { _ in 0 }, sleep: { _ in try await Task.sleep(for: .seconds(3600)) }, log: recorder
        )
        var gmt = Calendar(identifier: .gregorian)
        gmt.timeZone = .gmt
        connector = HealthConnector(source: health, outbox: outbox, calendar: gmt, now: { now.value })
        let source = Backend.Sources.Source(id: "healthkit", name: "health", place: .onPhone, status: .syncing)
        backend.script(Backend.Endpoints.MarkSourceConnected.self, Array(repeating: .success(.init(source: source)), count: 4))
        backend.script(
            Backend.Endpoints.SendSourceBatch.self,
            Array(repeating: .success(.init(source: source, queued: .init(items: 1))), count: 12)
        )
    }

    private func batchBodies() throws -> [Backend.Endpoints.SendSourceBatch.Body] {
        try database.writer.read { try Store.OutboxRow.filter(Column("operation") == "source.batch").order(Column("created_at"), Column.rowID).fetchAll($0) }
            .map { try Backend.Coding.decoder.decode(Backend.Endpoints.SendSourceBatch.Body.self, from: $0.payload) }
    }

    private func rowCount() throws -> Int {
        try database.writer.read { try Store.OutboxRow.fetchCount($0) }
    }

    private func dayKeys(from first: String, count: Int) -> [String] {
        let start = ISO8601DateFormatter().date(from: "\(first)T00:00:00Z") ?? .now
        return (0 ..< count).map { ScriptedHealth.key(start.addingTimeInterval(Double($0) * 86400)) }
    }

    // MARK: Connect

    @Test("connect with access queues connected then one batch of the last 14 completed days, and the requests go in that order")
    func connectQueuesTheBackfill() async throws {
        #expect(await connector.connect() == .connected)
        #expect(try await database.writer.read { try Store.OutboxRow.order(Column("created_at"), Column.rowID).fetchAll($0) }.map(\.operation) == [
            .sourceConnected,
            .sourceBatch,
        ])
        let body = try #require(try batchBodies().first)
        #expect(body.runType == .initialBackfill && body.items.count == 14)
        #expect(body.cursorAfter?.lastDay == "2026-11-02" && body.items.first?.day == "2026-10-20" && body.items.last?.day == "2026-11-02")
        await outbox.drain(reason: .manual)
        let sent = backend.sent
        #expect(sent.count == 2)
        let connected = try #require(sent[0] as? Backend.Endpoints.MarkSourceConnected)
        #expect(connected.method == .post && connected.path == .sourceConnected && connected.pathParameters == ["id": "healthkit"])
        #expect(try Backend.Coding.encoder.encode(connected.body) == Fixtures.data("06", "source.connected.request").compactJSON)
        let batch = try #require(sent[1] as? Backend.Endpoints.SendSourceBatch)
        #expect(batch.path == .sourceBatches && batch.idempotencyKey != nil && (batch.idempotencyKey?.uuidString.count ?? 0) >= 8)
        let fixture = try #require(try JSONSerialization.jsonObject(with: Fixtures.data("06", "source.batch.request")) as? [String: Any])
        let encoded = try #require(try JSONSerialization.jsonObject(with: Backend.Coding.encoder.encode(batch.body)) as? [String: Any])
        // The fixture shows an incremental sync (cursorBefore set); the first backfill has no cursorBefore to send.
        #expect(Set(encoded.keys).isSubset(of: Set(fixture.keys)) && Set(fixture.keys).subtracting(encoded.keys).isSubset(of: ["cursorBefore"]))
        let fixtureItem = try #require((fixture["items"] as? [[String: Any]])?.first)
        let item = try #require((encoded["items"] as? [[String: Any]])?.first)
        #expect(Set(item.keys).isSubset(of: Set(fixtureItem.keys)))
        #expect(try await outbox.sourceCursor("healthkit")?.initialDone == true)
    }

    @Test("access refused is denied and queues nothing; no Health on the device is unavailable")
    func deniedAndUnavailable() async throws {
        health.grants = false
        #expect(await connector.connect() == .denied)
        health.grants = true
        health.available = false
        #expect(await connector.connect() == .unavailable)
        #expect(try rowCount() == 0)
        #expect(try await outbox.sourceCursor("healthkit") == nil)
    }

    @Test("days with no snapshot are skipped; a run with no items queues no batch and leaves the first run open")
    func missingDaysAreSkipped() async throws {
        health.setDays(["2026-11-01", "2026-11-02", "2026-10-25"])
        #expect(await connector.connect() == .connected)
        #expect(try batchBodies().first?.items.map(\.day) == ["2026-10-25", "2026-11-01", "2026-11-02"])

        let other = try Store.LocalDatabase.inMemory()
        let now = now
        let second = Store.Outbox(database: other, sender: Store.ClientSender(client: backend), now: { now.value }, log: recorder)
        let empty = HealthConnector(source: ScriptedHealth(days: []), outbox: second, calendar: calendar, now: { now.value })
        #expect(await empty.connect() == .connected)
        let batches = try await other.writer.read { try Store.OutboxRow.filter(Column("operation") == "source.batch").fetchCount($0) }
        #expect(batches == 0)
        #expect(try await second.sourceCursor("healthkit")?.initialDone == false)
    }

    @Test("the backfill never asks for more than 30 days")
    func theBackfillIsCapped() async throws {
        try await connector.backfill(days: 130)
        let asked = try #require(health.requested.last)
        #expect(asked.count == 30 && asked.last == "2026-11-02" && !asked.contains("2026-11-03"))
        #expect(try batchBodies().allSatisfy { $0.items.count <= 100 })
    }

    @Test("connecting again does not send the first 14 days a second time")
    func reconnectDoesNotResend() async throws {
        #expect(await connector.connect() == .connected)
        #expect(await connector.connect() == .connected)
        #expect(try batchBodies().count == 1)
    }

    // MARK: Later days

    @Test("syncIfDue twice within 6 hours queues once; after 6 hours it sends only the days after the cursor, never today")
    func syncIsDueEverySixHours() async throws {
        #expect(await connector.connect() == .connected)
        now.advance(seconds: 3600)
        #expect(await connector.syncIfDue() == 0, "inside 6 hours of the connect")
        now.advance(seconds: 6 * 3600) // 2026-11-03T19:00 — the same day: nothing new
        #expect(await connector.syncIfDue() == 0)
        now.advance(seconds: 6 * 3600) // 2026-11-04T01:00: 2026-11-03 has now completed
        #expect(await connector.syncIfDue() == 1)
        #expect(await connector.syncIfDue() == 0, "again inside 6 hours")
        let bodies = try batchBodies()
        #expect(bodies.count == 2 && bodies[1].runType == .incrementalSync)
        #expect(bodies[1].items.map(\.day) == ["2026-11-03"] && bodies[1].cursorBefore?.lastDay == "2026-11-02" && bodies[1].cursorAfter?
            .lastDay == "2026-11-03")
        #expect(try await outbox.sourceCursor("healthkit")?.lastDay == "2026-11-03")
    }

    @Test("a day that failed to read stays pending, holds back the later days, and goes out next time with them; no day goes twice")
    func aFailedDayStaysPending() async throws {
        #expect(await connector.connect() == .connected)
        now.advance(seconds: 2 * 86400 + 3600) // 2026-11-05T13:00: 11-03 and 11-04 are complete
        health.setDays(["2026-11-04"]) // 11-03 failed
        #expect(await connector.syncIfDue() == 0)
        #expect(try await outbox.sourceCursor("healthkit")?.lastDay == "2026-11-02")
        now.advance(seconds: 6 * 3600)
        health.setDays(nil)
        #expect(await connector.syncIfDue() == 2)
        now.advance(seconds: 3600) // inside the 6 hours: not due, and no new day has finished
        #expect(await connector.syncIfDue() == 0)
        let days = try batchBodies().flatMap { $0.items.map(\.day) }
        #expect(days.count == Set(days).count, "no day is queued twice")
        #expect(days.suffix(2) == ["2026-11-03", "2026-11-04"])
    }

    @Test("access turned off in iOS Settings sends nothing and leaves the cursor as it is")
    func revokedSendsNothing() async throws {
        #expect(await connector.connect() == .connected)
        health.access = false
        now.advance(seconds: 2 * 86400)
        #expect(await connector.syncIfDue() == 0)
        #expect(try batchBodies().count == 1)
        #expect(try await outbox.sourceCursor("healthkit")?.lastDay == "2026-11-02")
    }

    @Test("a Health answer that arrives after stop() is dropped; nothing is queued")
    func stopDropsALateAnswer() async throws {
        let gate = Gate()
        health.gate = gate
        let connecting = Task { await connector.connect() }
        while health.requested.isEmpty {
            await Task.yield()
        }
        await connector.stop()
        gate.open()
        #expect(await connecting.value == .failed)
        #expect(try batchBodies().isEmpty)
        #expect(await connector.connect() == .failed)
    }

    // MARK: Privacy

    @Test("the text of an item is in no log event, no description and no error")
    func theTextStaysOutOfEveryLog() async {
        #expect(await connector.connect() == .connected)
        await outbox.drain(reason: .manual)
        backend.script(Backend.Endpoints.SendSourceBatch.self, [.failure(Backend.Failure(.invalidRequest, message: "refused"))])
        let item = ScriptedHealth.item("2026-11-02")
        #expect(item.canonicalText.contains(ScriptedHealth.sentinel))
        var seen = recorder.events.map { String(describing: $0) } + [String(describing: item), String(reflecting: item), "\(item)"]
        seen += [String(describing: Backend.Failure(.invalidRequest)), String(describing: OnDeviceResult.failed)]
        #expect(seen.allSatisfy { !$0.contains(ScriptedHealth.sentinel) && !$0.contains("8200") })
        #expect(recorder.events.isEmpty == false)
    }
}

private extension Data {
    /// The same JSON with whitespace removed and keys sorted, to compare with the encoder's bytes.
    var compactJSON: Data {
        guard let object = try? JSONSerialization.jsonObject(with: self),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return self }
        return data
    }
}
