import Foundation
@testable import Retrospect
import Testing

/// F32: after an entry is sent, Retro's real reply (POST /v2/conversation) replaces the fixed line; any failure keeps it.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LiveRetroReplyTests {
    private struct Tokens: Backend.TokenProviding {
        func accessToken() async throws -> String { "token" }
        func refreshAfterUnauthorized(failedToken _: String) async throws -> String { "token" }
    }

    private let now = Date(timeIntervalSince1970: 1_792_591_200)
    private let session = URLSession.stubbed()
    private let sender = ScriptedSender()
    private let scripted = ScriptedBackend()
    private let clock = TestClock()
    private let outbox: Store.Outbox
    private let data: LiveJournalData

    init() throws {
        let database = try Store.LocalDatabase.inMemory()
        let now = now
        let log = Platform.Log.Recorder()
        let client = Backend.Client(
            configuration: .resolve(.local, info: ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "42"], isRelease: false),
            session: session, tokens: Tokens(), reachability: ManualReachability(), clock: TestClock(), log: log
        )
        outbox = Store.Outbox(
            database: database, sender: sender, now: { now }, timeZone: { .gmt }, jitter: { $0 }, pick: { _ in 0 }, log: log
        )
        data = LiveJournalData(
            repository: Platform.Repositories.Journal(database: database, client: client, now: { now }, timeZone: { .gmt }),
            outbox: outbox, reachability: StreamingReachability(), now: { now }, timeZone: { .gmt },
            clock: clock, conversation: scripted
        )
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        while !condition() {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Sends one entry and lets the outbox deliver it; returns its id.
    private func sendEntry(_ text: String) async throws -> String {
        defer { StubProtocol.clear(session) }
        StubProtocol.register(on: session) { request in
            try (HTTPURLResponse.stub(request, status: 500), Fixtures.data("00", "error.internal"))
        }
        await data.load()
        await data.send(text: text)
        try await waitUntil { data.today.value?.count == 1 }
        let id = try #require(data.today.value?.first?.clientEntryId)
        await outbox.drain(reason: .manual)
        try await waitUntil { data.today.value?.first?.delivery == .sent }
        return id
    }

    private func answer(_ text: String) -> Result<Backend.Endpoints.Conversation.Response, Backend.Failure> {
        .success(.init(reply: .init(text: text)))
    }

    @Test("a reply arrives after the entry is sent, keyed by the entry's id, and the fixed line is kept for the fallback")
    func replyReplacesTheFixedLine() async throws {
        scripted.script(Backend.Endpoints.Conversation.self, [answer("that sounds like a good call.")])
        let id = try await sendEntry("  dentist went fine  ")
        try await waitUntil { data.reply(for: id) != nil }

        #expect(data.reply(for: id) == "that sounds like a good call.")
        #expect(data.acknowledgement(for: id) != nil)
        let sent = scripted.sent(Backend.Endpoints.Conversation.self)
        #expect(sent.count == 1)
        #expect(sent.first?.idempotencyKey?.uuidString.lowercased() == id)
        #expect(sent.first?.content.clientTurnId == id)
        #expect(sent.first?.content.text == "dentist went fine")
        // 1P review H1: the entry's server id goes with it, so deleting the entry deletes the reply and what came of it
        #expect(sent.first?.content.entryId == "server-\(id)".lowercased())
    }

    @Test("the thread line is the real reply once it came")
    func threadLine() async throws {
        scripted.script(Backend.Endpoints.Conversation.self, [answer("that sounds hard.")])
        let id = try await sendEntry("rough day")
        try await waitUntil { data.reply(for: id) != nil }
        #expect(data.retroLine(for: id) == "that sounds hard.")
    }

    @Test("a silent reply from the door is kept as silence")
    func silentFromTheDoor() async throws {
        scripted.script(Backend.Endpoints.Conversation.self, [answer("")])
        let id = try await sendEntry("just a note")
        try await waitUntil { data.reply(for: id) != nil }
        #expect(data.reply(for: id) == "")
        #expect(data.retroLine(for: id) == nil)
    }

    @Test("a refused reply (spend limit, no table yet) leaves the fixed line and the saved entry alone")
    func failureFallsBackQuietly() async throws {
        scripted.script(Backend.Endpoints.Conversation.self, [.failure(Backend.Failure(.spendLimited(retryAfter: nil)))])
        let id = try await sendEntry("a thought")
        try await waitUntil { !scripted.sent(Backend.Endpoints.Conversation.self).isEmpty }
        try await Task.sleep(for: .milliseconds(50))

        #expect(data.reply(for: id) == nil)
        #expect(data.acknowledgement(for: id) != nil)
        #expect(data.today.value?.first?.delivery == .sent)
        #expect(scripted.sent(Backend.Endpoints.Conversation.self).count == 1)
    }

    @Test("a timeout is asked again with the same key after a wait, and then lands")
    func timeoutRetriesInMemory() async throws {
        scripted.script(Backend.Endpoints.Conversation.self, [.failure(Backend.Failure(.upstreamTimeout)), answer("here.")])
        let id = try await sendEntry("slow one")
        try await waitUntil { clock.pendingSleeps == 1 }
        clock.advance(by: LiveJournalData.replyRetryWait)
        try await waitUntil { data.reply(for: id) != nil }

        let sent = scripted.sent(Backend.Endpoints.Conversation.self)
        #expect(sent.count == 2)
        #expect(sent.map { $0.content.clientTurnId } == [id, id])
        #expect(data.reply(for: id) == "here.")
    }

    @Test("A19: the old door's retryAfterSeconds is the wait before the same key is sent again: 5 s, not a fixed 20")
    func theDoorsHintIsTheWait() async throws {
        let slow = Backend.Failure(Backend.ErrorBody(code: "upstream_timeout", retryAfterSeconds: 5))
        scripted.script(Backend.Endpoints.Conversation.self, [.failure(slow), answer("here.")])
        let id = try await sendEntry("slow one")
        try await waitUntil { clock.pendingSleeps == 1 }
        clock.advance(by: .seconds(4))
        try await Task.sleep(for: .milliseconds(50))
        #expect(scripted.sent(Backend.Endpoints.Conversation.self).count == 1, "never sooner than the door said")
        clock.advance(by: .seconds(1))
        try await waitUntil { data.reply(for: id) == "here." }
        #expect(scripted.sent(Backend.Endpoints.Conversation.self).count == 2)
    }

    @Test("F358: the fixed line is never the final answer: a reply that could not be fetched is asked for again at the next look, and replaces it")
    func aReplyThatTimedOutIsAskedAgainLater() async throws {
        let slow = Backend.Failure(.upstreamTimeout)
        let timeouts = [Result<Backend.Endpoints.Conversation.Response, Backend.Failure>](
            repeating: .failure(slow), count: LiveJournalData.replyRetries + 1
        )
        scripted.script(Backend.Endpoints.Conversation.self, timeouts + [answer("here now."), answer("and this.")])
        let id = try await sendEntry("slow one")
        for asked in 1 ... LiveJournalData.replyRetries {
            try await waitUntil { scripted.sent(Backend.Endpoints.Conversation.self).count == asked && clock.pendingSleeps == 1 }
            clock.advance(by: LiveJournalData.replyRetryWait)
        }
        try await waitUntil { scripted.sent(Backend.Endpoints.Conversation.self).count == LiveJournalData.replyRetries + 1 }
        try await Task.sleep(for: .milliseconds(50))
        // gave up for now: the fixed line stands in
        #expect(data.reply(for: id) == nil && data.acknowledgement(for: id) != nil)

        // the next look at the entries (another message is sent) asks again, with the same key
        await data.send(text: "another")
        await outbox.drain(reason: .manual)
        try await waitUntil { data.reply(for: id) != nil }
        #expect(data.reply(for: id)?.isEmpty == false)
        #expect(scripted.sent(Backend.Endpoints.Conversation.self).count(where: { $0.content.clientTurnId == id }) == LiveJournalData.replyRetries + 2)
    }

    @Test("B113: a reply can take up to 300 s; both doors keep asking by themselves for at least that long")
    func theAsksCoverASlowReply() {
        #expect(LiveJournalData.replyRetryWait * LiveJournalData.replyRetries >= .seconds(300))
        #expect(LiveThreads.replyWait * (LiveThreads.replyAsks - 1) >= .seconds(300))
        // the server's retry-after is at most 20 s: the app never asks sooner than it says
        #expect(LiveJournalData.replyRetryWait >= .seconds(20) && LiveThreads.replyWait >= .seconds(20))
    }

    @Test("deleting an entry whose reply is waiting to be asked again: its words are never sent again")
    func deleteCancelsAWaitingReply() async throws {
        scripted.script(Backend.Endpoints.Conversation.self, [.failure(Backend.Failure(.upstreamTimeout)), answer("here.")])
        let id = try await sendEntry("slow one")
        try await waitUntil { clock.pendingSleeps == 1 }
        defer { StubProtocol.clear(session) }
        StubProtocol.register(on: session) { request in
            if request.httpMethod == "DELETE" {
                return try (HTTPURLResponse.stub(request, status: 200), Fixtures.data("02", "entry.delete"))
            }
            return try (HTTPURLResponse.stub(request, status: 500), Fixtures.data("00", "error.internal"))
        }

        #expect(await data.delete(id: id) == .done)
        clock.advance(by: LiveJournalData.replyRetryWait)
        try await Task.sleep(for: .milliseconds(50))

        #expect(scripted.sent(Backend.Endpoints.Conversation.self).count == 1, "the deleted entry's words went out again")
        #expect(data.reply(for: id) == nil)
    }

    @Test("the client sends a reply once: fetchReply alone retries, so the layers never stack")
    func clientDoesNotRetryConversation() throws {
        let request = try #require(Backend.Endpoints.Conversation(turnID: UUID(), text: "hi", createdAt: Date()))
        #expect(request.retry == .never)
        #expect(request.timeout <= Backend.Client.longestTimeout)
    }

    @Test("what the door takes: trimmed words up to 4,000 units; nothing for empty or longer")
    func requestLimits() {
        let turn = UUID()
        #expect(Backend.Endpoints.Conversation(turnID: turn, text: "   ", createdAt: now) == nil)
        #expect(Backend.Endpoints.Conversation(turnID: turn, text: String(repeating: "a", count: 4001), createdAt: now) == nil)
        #expect(Backend.Endpoints.Conversation(turnID: turn, text: String(repeating: "a", count: 4000), createdAt: now) != nil)
        #expect(Backend.Endpoints.Conversation(turnID: turn, text: " hi ", createdAt: now)?.content.text == "hi")
        #expect(Backend.Endpoints.Conversation(turnID: turn, text: "hi", createdAt: now)?.path == .conversation)
    }
}
