import Foundation
import GRDB
@testable import Retrospect
import Testing

/// YO.node: "still true" / "not right" on a belief through the outbox. One tap is one row; the drain posts it with the row's id as
/// the key and the bearer header; a refusal is final for that row; a lost connection keeps it; nothing of the person's is logged.
@Suite(.timeLimit(.minutes(1)))
struct OutboxYouTests {
    private struct Tokens: Backend.TokenProviding {
        func accessToken() async throws -> String { "token" }
        func refreshAfterUnauthorized(failedToken _: String) async throws -> String { "token" }
    }

    private let database: Store.LocalDatabase
    private let session = URLSession.stubbed()
    private let recorder = Platform.Log.Recorder()
    private let ref = Flows.NodeRef(kind: "answer", id: "701")

    init() throws {
        database = try Store.LocalDatabase.inMemory()
    }

    private func outbox(sender: (any Store.OutboxSending)? = nil) -> Store.Outbox {
        let client = Backend.Client(
            configuration: .resolve(.local, info: ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "42"], isRelease: false),
            session: session, tokens: Tokens(), reachability: ManualReachability(), clock: TestClock(), log: recorder
        )
        return Store.Outbox(
            database: database, sender: sender ?? Store.ClientSender(client: client), jitter: { _ in .zero }, pick: { _ in 0 },
            sleep: { _ in try await Task.sleep(for: .seconds(3600)) }, log: recorder
        )
    }

    private func rows() throws -> [Store.OutboxRow] {
        try database.writer.read { try Store.OutboxRow.order(Column("created_at"), Column.rowID).fetchAll($0) }
    }

    @Test("a tap queues one you.verdict row and the drain posts it with the row's id as the key")
    func aTapIsOneRowSentOnce() async throws {
        defer { StubProtocol.clear(session) }
        StubProtocol.register(on: session) { request in
            try (HTTPURLResponse.stub(request, status: 200), Fixtures.data("05", "verdict.response"))
        }
        let outbox = outbox()
        let id = try await outbox.enqueueVerdict(ref: ref, verdict: .stillTrue)

        let queued = try #require(rows().first)
        #expect(try rows().count == 1)
        #expect(queued.operation == .youVerdict)
        #expect(queued.entityID == "answer/701")
        #expect(queued.id == id.uuidString.lowercased())
        #expect(String(data: queued.payload, encoding: .utf8) == #"{"verdict":"stillTrue"}"#, "no note key")

        await outbox.drain(reason: .manual)

        let request = try #require(StubProtocol.requests(on: session).first)
        #expect(StubProtocol.requests(on: session).count == 1)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/v2/you/claims/answer/701/verdict")
        #expect(request.value(forHTTPHeaderField: "Idempotency-Key")?.lowercased() == id.uuidString.lowercased())
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token")
        #expect(try rows().first?.status == .done)
        let entries = try await database.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM entries") }
        #expect(entries == 0)
    }

    @Test("not right sends the word notRight, never stillTrue")
    func theNoIsSentAsNo() async throws {
        defer { StubProtocol.clear(session) }
        StubProtocol.register(on: session) { request in
            try (HTTPURLResponse.stub(request, status: 200), Fixtures.data("05", "verdict.response.notright"))
        }
        let outbox = outbox()
        try await outbox.enqueueVerdict(ref: .init(kind: "fact", id: "9"), verdict: .notRight)
        await outbox.drain(reason: .manual)
        let request = try #require(StubProtocol.requests(on: session).first)
        #expect(request.url?.path == "/v2/you/claims/fact/9/verdict")
        let body = try #require(request.httpBody)
        #expect(try JSONSerialization.jsonObject(with: body) as? [String: String] == ["verdict": "notRight"])
    }

    @Test("a second tap on the same claim is a second row with its own id")
    func twoTapsTwoRows() async throws {
        let outbox = outbox()
        let first = try await outbox.enqueueVerdict(ref: ref, verdict: .stillTrue)
        let second = try await outbox.enqueueVerdict(ref: ref, verdict: .stillTrue)
        #expect(first != second)
        #expect(try Set(rows().map(\.id)).count == 2)
        #expect(try rows().map(\.entityID) == ["answer/701", "answer/701"])
    }

    @Test("not_found is final and logged as a count; another claim still goes; 5xx retries; offline pauses")
    func outcomes() async throws {
        let sender = ScriptedSender()
        let outbox = outbox(sender: sender)
        let gone = try await outbox.enqueueVerdict(ref: .init(kind: "answer", id: "gone"), verdict: .stillTrue)
        let other = try await outbox.enqueueVerdict(ref: .init(kind: "answer", id: "other"), verdict: .stillTrue)
        sender.script(gone.uuidString.lowercased(), [.failure(Backend.Failure(.notFound))])
        await outbox.drain(reason: .manual)
        let byID = try Dictionary(uniqueKeysWithValues: rows().map { ($0.id, $0.status) })
        #expect(byID[gone.uuidString.lowercased()] == .dead)
        #expect(byID[other.uuidString.lowercased()] == .done)

        let flaky = try await outbox.enqueueVerdict(ref: .init(kind: "fact", id: "f"), verdict: .stillTrue)
        sender.script(flaky.uuidString.lowercased(), [.failure(Backend.Failure(.internal)), .failure(Backend.Failure(.offline))])
        await outbox.drain(reason: .manual)
        #expect(try rows().first { $0.id == flaky.uuidString.lowercased() }?.status == .pending, "5xx retries")
        await outbox.drain(reason: .manual)
        #expect(try rows().first { $0.id == flaky.uuidString.lowercased() }?.status == .pending, "offline keeps it")
    }

    @Test("queuedVerdicts: pending and in-flight rows by claim, not delivered or refused ones")
    func queued() async throws {
        let sender = ScriptedSender()
        let outbox = outbox(sender: sender)
        #expect(outbox.queuedVerdicts().isEmpty)
        let dead = try await outbox.enqueueVerdict(ref: .init(kind: "answer", id: "d"), verdict: .notRight)
        sender.script(dead.uuidString.lowercased(), [.failure(Backend.Failure(.notFound))])
        await outbox.drain(reason: .manual)
        try await outbox.enqueueVerdict(ref: .init(kind: "answer", id: "done"), verdict: .stillTrue)
        await outbox.drain(reason: .manual)
        #expect(outbox.queuedVerdicts().isEmpty)

        let sleeper = ScriptedSender()
        let waiting = self.outbox(sender: sleeper)
        let a = try await waiting.enqueueVerdict(ref: ref, verdict: .stillTrue)
        sleeper.script(a.uuidString.lowercased(), [.failure(Backend.Failure(.offline))])
        await waiting.drain(reason: .manual)
        try await waiting.enqueueVerdict(ref: ref, verdict: .notRight)
        #expect(waiting.queuedVerdicts()["answer/701"] == .notRight, "the newest wins")
    }

    @Test("a row written by a newer build is left alone")
    func unknownOperationIsLeftAlone() async throws {
        let outbox = outbox()
        let queuedAt = Date()
        try await database.writer.write {
            try Store.OutboxRow(
                id: "00000000-0000-4000-8000-0000000000aa", operation: .unknown, entityID: "answer/701", payload: Data("{}".utf8), attempts: 0,
                nextAttemptAt: queuedAt, status: .pending, lastErrorCode: nil, createdAt: queuedAt
            ).insert($0)
        }
        #expect(outbox.queuedVerdicts().isEmpty)
        await outbox.drain(reason: .manual)
        #expect(try rows().first?.status == .pending)
    }

    @Test("no belief or note reaches a log line")
    func logsCarryTheOperationOnly() async throws {
        let outbox = outbox(sender: ScriptedSender())
        try await outbox.enqueueVerdict(ref: .init(kind: "answer", id: "secret-claim-id"), verdict: .notRight)
        await outbox.drain(reason: .manual)
        let text = recorder.events.map { "\($0)" }.joined(separator: "\n")
        #expect(text.contains("youVerdict"))
        #expect(!text.contains("secret-claim-id"))
    }
}
