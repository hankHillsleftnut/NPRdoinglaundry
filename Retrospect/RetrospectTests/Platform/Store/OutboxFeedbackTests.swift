import Foundation
import GRDB
@testable import Retrospect
import Testing

/// PC.feedback: "more like this" / "less like this" through the outbox (contract 03 §5). One tap is one row; the drain
/// posts it once with the row's id as the key; a refusal is final, a lost connection keeps it; nothing of the person's
/// goes to the log.
@Suite(.timeLimit(.minutes(1)))
struct OutboxFeedbackTests {
    private struct Tokens: Backend.TokenProviding {
        func accessToken() async throws -> String { "token" }
        func refreshAfterUnauthorized(failedToken _: String) async throws -> String { "token" }
    }

    private let database: Store.LocalDatabase
    private let session = URLSession.stubbed()
    private let recorder = Platform.Log.Recorder()
    private let feedbackID = UUID(uuidString: "AA11BB22-CC33-4D44-8E55-FF6677889900") ?? UUID()

    init() throws {
        database = try Store.LocalDatabase.inMemory()
    }

    private func outbox(sender: (any Store.OutboxSending)? = nil, retryImmediately: Bool = false) -> Store.Outbox {
        let client = Backend.Client(
            configuration: .resolve(.local, info: ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "42"], isRelease: false),
            session: session, tokens: Tokens(), reachability: ManualReachability(), clock: TestClock(), log: recorder
        )
        return Store.Outbox(
            database: database, sender: sender ?? Store.ClientSender(client: client), jitter: { retryImmediately ? .zero : $0 }, pick: { _ in 0 },
            sleep: { _ in try await Task.sleep(for: .seconds(3600)) }, log: recorder
        )
    }

    private func rows() throws -> [Store.OutboxRow] {
        try database.writer.read { try Store.OutboxRow.order(Column("created_at"), Column.rowID).fetchAll($0) }
    }

    @Test("a tap queues one row and the drain posts it once with its own id as the key")
    func aTapIsOneRowSentOnce() async throws {
        defer { StubProtocol.clear(session) }
        StubProtocol.register(on: session) { request in
            try (HTTPURLResponse.stub(request, status: 201), Fixtures.data("03", "feedback.response"))
        }
        let outbox = outbox()

        let id = try await outbox.enqueueEpisodeFeedback(episodeID: "ep1", verdict: .more, id: feedbackID)

        #expect(id == feedbackID)
        let queued = try #require(rows().first)
        #expect(try rows().count == 1)
        #expect(queued.operation == .episodeFeedback)
        #expect(queued.entityID == "ep1")
        #expect(queued.id == feedbackID.uuidString.lowercased())
        #expect(queued.status == .pending)

        await outbox.drain(reason: .manual)

        let requests = StubProtocol.requests(on: session)
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/v2/episodes/ep1/feedback")
        let key = try #require(request.value(forHTTPHeaderField: "Idempotency-Key"))
        let sent = try #require(request.httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: sent) as? [String: String])
        #expect(body == ["clientFeedbackId": feedbackID.uuidString.lowercased(), "verdict": "more", "given": "tap"])
        #expect(key == body["clientFeedbackId"])
        #expect(body["text"] == nil)
        #expect(try rows().first?.status == .done)
    }

    @Test("a replayed 200 with the same row is done too")
    func aReplayIsDone() async throws {
        defer { StubProtocol.clear(session) }
        StubProtocol.register(on: session) { request in
            try (HTTPURLResponse.stub(request, status: 200), Fixtures.data("03", "feedback.response"))
        }
        let outbox = outbox()
        try await outbox.enqueueEpisodeFeedback(episodeID: "ep1", verdict: .less, id: feedbackID)

        await outbox.drain(reason: .manual)

        #expect(try rows().first?.status == .done)
    }

    @Test("a second verdict on the same episode is a new row with a new id")
    func changingYourMindIsANewRow() async throws {
        let outbox = outbox()
        let first = try await outbox.enqueueEpisodeFeedback(episodeID: "ep1", verdict: .more)
        let second = try await outbox.enqueueEpisodeFeedback(episodeID: "ep1", verdict: .less)

        #expect(first != second)
        #expect(try rows().map(\.entityID) == ["ep1", "ep1"])
        #expect(try Set(rows().map(\.id)).count == 2)
    }

    @Test("idempotency_mismatch and not_found are final, with no retry")
    func refusalsAndOffline() async throws {
        defer { StubProtocol.clear(session) }
        let outbox = outbox()
        let mismatch = UUID(uuidString: "00000000-0000-4000-8000-0000000000f1") ?? UUID()
        let missing = UUID(uuidString: "00000000-0000-4000-8000-0000000000f2") ?? UUID()
        try await outbox.enqueueEpisodeFeedback(episodeID: "mismatch", verdict: .more, id: mismatch)
        try await outbox.enqueueEpisodeFeedback(episodeID: "missing", verdict: .more, id: missing)
        StubProtocol.register(on: session) { request in
            let path = request.url?.path ?? ""
            if path.contains("mismatch") {
                return try (HTTPURLResponse.stub(request, status: 409), Fixtures.data("03", "error.idempotency_mismatch"))
            }
            return try (HTTPURLResponse.stub(request, status: 404), Fixtures.data("03", "error.not_found"))
        }

        await outbox.drain(reason: .manual)

        let byEntity = try Dictionary(uniqueKeysWithValues: rows().map { ($0.entityID, $0.status) })
        #expect(byEntity == ["mismatch": .dead, "missing": .dead])
        #expect(StubProtocol.requests(on: session).count == 2, "no retry of a refusal")
    }

    @Test("a lost connection keeps the row, and the next drain sends it with the same bytes")
    func offlineKeepsTheRow() async throws {
        let sender = ScriptedSender()
        let id = UUID(uuidString: "00000000-0000-4000-8000-0000000000f3") ?? UUID()
        sender.script(id.uuidString.lowercased(), [.failure(Backend.Failure(.offline))])
        let outbox = outbox(sender: sender)
        try await outbox.enqueueEpisodeFeedback(episodeID: "later", verdict: .less, id: id)

        await outbox.drain(reason: .manual)
        #expect(try row(id).status == .pending)

        await outbox.drain(reason: .manual)
        #expect(try row(id).status == .done)
        #expect(sender.sends.count == 2)
        #expect(sender.sends.map(\.payload).first == sender.sends.map(\.payload).last)
    }

    struct RefusalScenario: Sendable {
        let exhaustedRetries: Bool
        let queuedBeforeRefusal: Bool
    }

    @Test(
        "second and third verdicts pass a refused feedback row in order",
        arguments: [
            RefusalScenario(exhaustedRetries: false, queuedBeforeRefusal: false),
            RefusalScenario(exhaustedRetries: false, queuedBeforeRefusal: true),
            RefusalScenario(exhaustedRetries: true, queuedBeforeRefusal: false),
            RefusalScenario(exhaustedRetries: true, queuedBeforeRefusal: true),
        ]
    )
    func laterVerdictsPassRefusedFeedback(scenario: RefusalScenario) async throws {
        let sender = ScriptedSender()
        let outbox = outbox(sender: sender, retryImmediately: true)
        let first = try await outbox.enqueueEpisodeFeedback(episodeID: "ep1", verdict: .more)
        let firstKey = first.uuidString.lowercased()
        let attempts = scenario.exhaustedRetries ? 5 : 1
        let failure = Backend.Failure(scenario.exhaustedRetries ? .transport : .notFound)
        sender.script(firstKey, Array(repeating: .failure(failure), count: attempts))
        var later: [UUID] = []
        if scenario.queuedBeforeRefusal {
            try await later.append(outbox.enqueueEpisodeFeedback(episodeID: "ep1", verdict: .less))
            try await later.append(outbox.enqueueEpisodeFeedback(episodeID: "ep1", verdict: .more))
        }
        // With no later rows, each manual trigger advances one immediately due retry.
        for _ in 0 ..< attempts {
            await outbox.drain(reason: .manual)
        }
        #expect(try row(first).status == .dead)
        if !scenario.queuedBeforeRefusal {
            try await later.append(outbox.enqueueEpisodeFeedback(episodeID: "ep1", verdict: .less))
            try await later.append(outbox.enqueueEpisodeFeedback(episodeID: "ep1", verdict: .more))
        }
        await outbox.drain(reason: .manual)
        #expect(try rows().map(\.status) == [.dead, .done, .done])
        #expect(sender.sends.map(\.id) == Array(repeating: firstKey, count: attempts) + later.map { $0.uuidString.lowercased() })
        #expect(try rows().map(\.entityID) == ["ep1", "ep1", "ep1"])
        for sent in sender.sends {
            let body = try Backend.Coding.decoder.decode(Backend.Endpoints.EpisodeFeedback.Body.self, from: sent.payload)
            #expect(body.clientFeedbackId == sent.id)
        }
    }

    @Test("second and third taps reach the episode feedback endpoint with their own keys after a refusal")
    func laterTapsReachTheServer() async throws {
        defer { StubProtocol.clear(session) }
        let firstKey = feedbackID.uuidString.lowercased()
        StubProtocol.register(on: session) { request in
            let body = try #require(request.httpBody)
            let feedback = try Backend.Coding.decoder.decode(Backend.Endpoints.EpisodeFeedback.Body.self, from: body)
            if feedback.clientFeedbackId == firstKey {
                return try (HTTPURLResponse.stub(request, status: 404), Fixtures.data("03", "error.not_found"))
            }
            return try (HTTPURLResponse.stub(request, status: 201), Fixtures.data("03", "feedback.response"))
        }
        let outbox = outbox()
        try await outbox.enqueueEpisodeFeedback(episodeID: "ep1", verdict: .more, id: feedbackID)
        let second = try await outbox.enqueueEpisodeFeedback(episodeID: "ep1", verdict: .less)
        let third = try await outbox.enqueueEpisodeFeedback(episodeID: "ep1", verdict: .more)
        await outbox.drain(reason: .manual)
        let requests = StubProtocol.requests(on: session)
        #expect(requests.map { $0.value(forHTTPHeaderField: "Idempotency-Key") } == [firstKey, second.uuidString.lowercased(), third.uuidString.lowercased()])
        #expect(requests.map(\.httpMethod) == ["POST", "POST", "POST"])
        #expect(requests.map { $0.url?.path } == Array(repeating: "/v2/episodes/ep1/feedback", count: 3))
        #expect(try rows().map(\.status) == [.dead, .done, .done])
    }

    @Test("pending feedback keeps later choices in order while waiting for retry")
    func pendingFeedbackStillBlocksLaterChoices() async throws {
        let sender = ScriptedSender()
        let outbox = outbox(sender: sender)
        let first = try await outbox.enqueueEpisodeFeedback(episodeID: "ep1", verdict: .more)
        sender.script(first.uuidString.lowercased(), [.failure(Backend.Failure(.transport))])
        try await outbox.enqueueEpisodeFeedback(episodeID: "ep1", verdict: .less)
        try await outbox.enqueueEpisodeFeedback(episodeID: "ep1", verdict: .more)
        await outbox.drain(reason: .manual)
        #expect(sender.sends.map(\.id) == [first.uuidString.lowercased()])
        #expect(try rows().map(\.status) == [.pending, .pending, .pending])
    }

    @Test("after the outbox is stopped nothing is sent")
    func stoppedSendsNothing() async {
        defer { StubProtocol.clear(session) }
        StubProtocol.register(on: session) { request in
            try (HTTPURLResponse.stub(request, status: 201), Fixtures.data("03", "feedback.response"))
        }
        let outbox = outbox()
        await outbox.stop()

        _ = try? await outbox.enqueueEpisodeFeedback(episodeID: "ep1", verdict: .more)
        await outbox.drain(reason: .manual)

        #expect(StubProtocol.requests(on: session).isEmpty)
    }

    @Test("the log carries the operation's name and nothing of the episode or the verdict; feedback is not an unsent entry")
    func nothingPersonalIsLogged() async throws {
        let outbox = outbox()
        try await outbox.enqueueEpisodeFeedback(episodeID: "ep1", verdict: .more, id: feedbackID)

        #expect(recorder.events == [.outbox(.enqueued(operation: .episodeFeedback))])
        #expect(try await outbox.unsentCount() == 0, "a verdict is not the person's words: sign-out doesn't ask about it")
    }

    private func row(_ id: UUID) throws -> Store.OutboxRow {
        try #require(try database.writer.read { try Store.OutboxRow.fetchOne($0, key: id.uuidString.lowercased()) })
    }
}
