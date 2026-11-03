import Foundation
@testable import Retrospect
import Testing

/// ATT.2a's acceptance test: anything that takes `any Backend.Sending` can be fed a scripted backend
/// instead of a real `Backend.Client`, and the script records, gates, cancels and refuses as promised.
@Suite(.timeLimit(.minutes(1)))
struct ScriptedBackendTests {
    private let backend = ScriptedBackend()
    /// 2026-10-21 14:00 UTC: the fixtures' day.
    private let now = Date(timeIntervalSince1970: 1_792_591_200)

    /// The contract fixtures are enveloped (`{"success": true, "data": {...}}`), as the server answers.
    private func todayFromFixture() throws -> Backend.Endpoints.EntriesToday.Today {
        try Backend.Coding.decoder.decode(Backend.Envelope<Backend.Endpoints.EntriesToday.Today>.self, from: Fixtures.data("02", "entries.today")).data
    }

    private func createdFromFixture() throws -> Backend.Endpoints.CreateEntry.Created {
        try Backend.Coding.decoder.decode(Backend.Envelope<Backend.Endpoints.CreateEntry.Created>.self, from: Fixtures.data("02", "entry.create.response")).data
    }

    private func entryRow(id: String) throws -> Store.OutboxRow {
        let body = try Backend.Endpoints.CreateEntry.Body(
            text: "dentist at 3", kind: .typed, clientEntryID: #require(UUID(uuidString: id)), createdAt: now
        )
        return try Store.OutboxRow(
            id: id, operation: .entryCreate, entityID: id, payload: Backend.Coding.encoder.encode(body), attempts: 0,
            nextAttemptAt: now, status: .inFlight, lastErrorCode: nil, createdAt: now
        )
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        while !condition() {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    // (a) a repository takes the scripted backend in place of the client
    @Test("the journal repository refreshes today from a scripted EntriesToday, and the backend recorded that one send")
    func theJournalRepositoryReadsAScriptedToday() async throws {
        let today = try todayFromFixture()
        backend.script(Backend.Endpoints.EntriesToday.self, [.success(today)])
        let now = now
        let repository = try Platform.Repositories.Journal(
            database: .inMemory(), client: backend, now: { now }, timeZone: { .gmt }
        )

        let entries = try await repository.refreshToday(day: today.date)

        #expect(entries == today.entries)
        #expect(!entries.isEmpty)
        #expect(backend.sent(Backend.Endpoints.EntriesToday.self).count == 1)
        #expect(backend.sent.count == 1)
        #expect(await repository.cachedToday(day: today.date) == today.entries)
    }

    // (b) the outbox's production sender takes the scripted backend in place of the client
    @Test("the client sender sends an entryCreate row as a CreateEntry carrying the row's key")
    func theClientSenderSendsThroughTheScript() async throws {
        let id = "00000000-0000-4000-8000-0000000002a1"
        backend.script(Backend.Endpoints.CreateEntry.self, [.success(try createdFromFixture())])
        let sender = Store.ClientSender(client: backend)

        let result = try await sender.send(entryRow(id: id))

        let sent = backend.sent(Backend.Endpoints.CreateEntry.self)
        #expect(sent.count == 1)
        #expect(sent.first?.clientEntryID == UUID(uuidString: id))
        #expect(sent.first?.idempotencyKey == UUID(uuidString: id))
        #expect(sent.first?.content.clientEntryId == id)
        #expect(result.serverID != nil)
    }

    // (c) a gated answer waits
    @Test("a gated answer stays pending until the gate opens, then arrives")
    func aGatedAnswerWaitsForTheGate() async throws {
        let today = try todayFromFixture()
        let gate = Gate()
        backend.script(Backend.Endpoints.EntriesToday.self, [.success(today)])
        backend.hold(Backend.Endpoints.EntriesToday.self, behind: gate)
        let backend = backend

        let waiting = Task { try await backend.send(Backend.Endpoints.EntriesToday()) }
        try await waitUntil { gate.waiting == 1 }
        #expect(backend.sent.count == 1, "the send is recorded while it waits")
        #expect(gate.waiting == 1, "nothing answered before the gate opened")

        gate.open()
        let answer = try await waiting.value
        #expect(answer.entries == today.entries)
    }

    @Test("cancelling the task that waits on a gated answer throws CancellationError")
    func cancellingAGatedSendThrowsCancellation() async throws {
        let gate = Gate()
        backend.script(Backend.Endpoints.EntriesToday.self, [.success(try todayFromFixture())])
        backend.hold(Backend.Endpoints.EntriesToday.self, behind: gate)
        let backend = backend

        let waiting = Task { try await backend.send(Backend.Endpoints.EntriesToday()) }
        try await waitUntil { gate.waiting == 1 }
        waiting.cancel()

        await #expect(throws: CancellationError.self) { try await waiting.value }
        #expect(gate.waiting == 0)
    }

    @Test("a send from an already-cancelled task throws CancellationError without being answered")
    func anAlreadyCancelledTaskIsNotAnswered() async throws {
        backend.script(Backend.Endpoints.EntriesToday.self, [.success(try todayFromFixture())])
        let backend = backend

        let task = Task {
            while !Task.isCancelled {
                await Task.yield()
            }
            return try await backend.send(Backend.Endpoints.EntriesToday())
        }
        task.cancel()

        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(backend.sent.isEmpty, "a cancelled task never reaches the backend")
    }

    @Test("cancelling one of two gated sends on the same gate fails only that one; the other is still answered")
    func cancellingOneGatedSendKeepsTheOther() async throws {
        let today = try todayFromFixture()
        let gate = Gate()
        backend.script(Backend.Endpoints.EntriesToday.self, [.success(today), .success(today)])
        backend.hold(Backend.Endpoints.EntriesToday.self, behind: gate)
        let backend = backend

        let stale = Task { try await backend.send(Backend.Endpoints.EntriesToday()) }
        try await waitUntil { gate.waiting == 1 }
        let fresh = Task { try await backend.send(Backend.Endpoints.EntriesToday()) }
        try await waitUntil { gate.waiting == 2 }

        stale.cancel()
        await #expect(throws: CancellationError.self) { try await stale.value }
        #expect(gate.waiting == 1, "the other waiter is untouched by the cancel")

        gate.open()
        let answer = try await fresh.value
        #expect(answer.entries == today.entries)
        #expect(backend.sent.count == 2)
    }

    @Test("gated sends released together are answered in the order they were sent")
    func gatedSendsAreAnsweredInSendOrder() async throws {
        let today = try todayFromFixture()
        let gate = Gate()
        backend.script(Backend.Endpoints.EntriesToday.self, [.failure(Backend.Failure(.offline)), .success(today)])
        backend.hold(Backend.Endpoints.EntriesToday.self, behind: gate)
        let backend = backend

        let first = Task { try await backend.send(Backend.Endpoints.EntriesToday()) }
        try await waitUntil { gate.waiting == 1 }
        let second = Task { try await backend.send(Backend.Endpoints.EntriesToday()) }
        try await waitUntil { gate.waiting == 2 }

        gate.open()
        await #expect(throws: Backend.Failure(.offline)) { try await first.value }
        let answer = try await second.value
        #expect(answer.entries == today.entries)
    }

    // (d) an unscripted endpoint is a failure, not a crash
    @Test("an endpoint with nothing scripted throws Backend.Failure")
    func anUnscriptedEndpointThrowsAFailure() async throws {
        let backend = backend

        await #expect(throws: Backend.Failure.self) { try await backend.send(Backend.Endpoints.EntriesToday()) }
        #expect(backend.sent.count == 1, "the refused send is still recorded")
    }

    @Test("a scripted failure comes back as that failure, and the script is consumed in order")
    func aScriptedFailureComesBackInOrder() async throws {
        let today = try todayFromFixture()
        backend.script(Backend.Endpoints.EntriesToday.self, [.failure(Backend.Failure(.offline)), .success(today)])
        let backend = backend

        await #expect(throws: Backend.Failure(.offline)) { try await backend.send(Backend.Endpoints.EntriesToday()) }
        let answer = try await backend.send(Backend.Endpoints.EntriesToday())
        #expect(answer.entries == today.entries)
        await #expect(throws: Backend.Failure.self) { try await backend.send(Backend.Endpoints.EntriesToday()) }
        #expect(backend.sent(Backend.Endpoints.EntriesToday.self).count == 3)
    }

    @Test("Backend.Client is a Backend.Sending, so production code and tests share the seam")
    func theClientIsASending() {
        struct Tokens: Backend.TokenProviding {
            func accessToken() async throws -> String { "token" }
            func refreshAfterUnauthorized(failedToken _: String) async throws -> String { "token" }
        }
        let client: any Backend.Sending = Backend.Client(
            configuration: .resolve(.local, info: ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "42"], isRelease: false),
            session: URLSession.stubbed(), tokens: Tokens(), reachability: ManualReachability(), clock: TestClock(),
            log: Platform.Log.Recorder()
        )
        #expect(client is Backend.Client)
    }
}
