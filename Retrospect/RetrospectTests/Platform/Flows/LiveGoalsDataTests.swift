import Foundation
@testable import Retrospect
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LiveGoalsDataTests {
    private typealias Stack = Platform.PersonStack
    private final class HoldingProtocol: URLProtocol, @unchecked Sendable {
        private static let lock = NSLock()
        private static var parked: [String: [HoldingProtocol]] = [:]
        private static var bodies: [String: Data] = [:]

        static func session(answering body: Data) -> (session: URLSession, id: String) {
            let id = UUID().uuidString
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [HoldingProtocol.self]
            configuration.httpAdditionalHeaders = [StubProtocol.sessionHeader: id]
            configuration.urlCache = nil
            lock.withLock { bodies[id] = body }
            return (URLSession(configuration: configuration), id)
        }

        static func held(_ id: String) -> Int {
            lock.withLock { parked[id]?.count ?? 0 }
        }

        static func release(_ id: String) {
            let (waiting, body) = lock.withLock { (parked.removeValue(forKey: id) ?? [], bodies[id] ?? Data()) }
            for item in waiting {
                DispatchQueue.global().async {
                    let response = HTTPURLResponse.stub(item.request)
                    item.client?.urlProtocol(item, didReceive: response, cacheStoragePolicy: .notAllowed)
                    item.client?.urlProtocol(item, didLoad: body)
                    item.client?.urlProtocolDidFinishLoading(item)
                }
            }
        }

        override static func canInit(with _: URLRequest) -> Bool { true }
        override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let id = request.value(forHTTPHeaderField: StubProtocol.sessionHeader) else { return }
            Self.lock.withLock { Self.parked[id, default: []].append(self) }
        }

        override func stopLoading() {}
    }

    @MainActor
    private struct World {
        let session: URLSession
        let network = ManualReachability()
        let stack: Stack

        init(user: String, session: URLSession = .stubbed(), sender: (any Store.OutboxSending)? = nil) throws {
            self.session = session
            let network = network
            let client = Backend.Client(
                configuration: .resolve(.local, info: ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "42"], isRelease: false),
                session: session, tokens: Tokens(), reachability: network, clock: TestClock(), log: Platform.Log.Recorder()
            )
            let environment = Platform.AppEnvironment.preview()
            stack = try Stack.open(
                database: Store.LocalDatabase.inMemory(ownerUserID: user), userID: user,
                using: .init(client: client, session: environment.session, reachability: network, log: environment.log),
                sender: sender
            )
        }

        func serve(_ name: String) throws {
            let body = try JSONSerialization.data(withJSONObject: ["success": true, "data": JSONSerialization.jsonObject(with: Fixtures.data("04", name))])
            StubProtocol.register(on: session) { request in (HTTPURLResponse.stub(request), body) }
        }

        func requests(to path: String) -> Int {
            StubProtocol.requests(on: session).filter { $0.url?.path == path }.count
        }
    }

    private static func settle(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0 ..< 500 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition(), "did not settle")
    }

    @Test("person A's late read never reaches person B")
    func crossPerson() async throws {
        let body = try JSONSerialization.data(withJSONObject: ["success": true, "data": JSONSerialization.jsonObject(with: Fixtures.data("04", "goals.read"))])
        let held = HoldingProtocol.session(answering: body)
        let a = try World(user: "user-a", session: held.session)
        let stackA = a.stack
        let loadA = Task { @MainActor in await stackA.goalsData.load() }
        try await Self.settle { HoldingProtocol.held(held.id) == 1 }
        await stackA.close()

        let b = try World(user: "user-b")
        try b.serve("goals.read.empty")
        await b.stack.goalsData.load()
        #expect(b.stack.goalsData.state == .empty)

        HoldingProtocol.release(held.id)
        await loadA.value
        #expect(stackA.goalsData.state == .loading)
        #expect(b.stack.goalsData.state == .empty)
        #expect(b.requests(to: "/v2/goals/read") == 1)
        await b.stack.close()
    }

    private struct Tokens: Backend.TokenProviding {
        func accessToken() async throws -> String { "token" }
        func refreshAfterUnauthorized(failedToken _: String) async throws -> String { "token" }
    }

    private let session = URLSession.stubbed()
    private let network = ManualReachability()
    private let log = Platform.Log.Recorder()
    private let repository: Platform.Repositories.Goals
    private let data: LiveGoalsData

    init() {
        let client = Backend.Client(
            configuration: .resolve(.local, info: ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "42"], isRelease: false),
            session: session, tokens: Tokens(), reachability: network, clock: TestClock(), jitter: { _ in .zero }, log: log
        )
        repository = Platform.Repositories.Goals(client: client)
        data = LiveGoalsData(repository: repository)
    }

    private func serve(_ bytes: Data, status: Int = 200) throws {
        let body: Data = if status == 200 {
            try JSONSerialization.data(withJSONObject: ["success": true, "data": JSONSerialization.jsonObject(with: bytes)])
        } else {
            bytes
        }
        StubProtocol.register(on: session) { request in (HTTPURLResponse.stub(request, status: status), body) }
    }

    @Test func fixtureWordsDatesAndOrderPassThroughWithoutLoggingContent() async throws {
        let bytes = try Fixtures.data("04", "goals.read")
        let wire = try #require(Backend.Coding.decoder.decode(Backend.Goals.ReadOut.self, from: bytes).read)
        try serve(bytes)
        await data.load()
        guard case let .content(read) = data.state else { Issue.record("expected content"); return }
        #expect(read.asOf == wire.asOf)
        #expect(read.lines.count == wire.lines.count)
        for (line, sent) in zip(read.lines, wire.lines) {
            #expect(line.key == sent.key && line.text == sent.text && line.isGuess == sent.guess)
            #expect(line.evidence.map(\.kind) == sent.basedOn.map(\.kind))
            #expect(line.evidence.map(\.at) == sent.basedOn.map(\.at))
            #expect(line.evidence.map(\.text) == sent.basedOn.map(\.text))
            for event in log.events {
                let recorded = String(describing: event)
                #expect(!recorded.contains(sent.text))
                for evidence in sent.basedOn {
                    #expect(!recorded.contains(evidence.text))
                }
                #expect(ContentCheck.values(in: event).isEmpty)
            }
        }
        #expect(!log.events.isEmpty)
        let request = try #require(StubProtocol.requests(on: session).first)
        #expect(request.httpMethod == "GET" && request.url?.path == "/v2/goals/read")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token")
        #expect(request.httpBody == nil && request.url?.query == nil)
    }

    @Test func nullAndZeroLinesAreEmpty() async throws {
        for bytes in try [Fixtures.data("04", "goals.read.empty"), Data(#"{"read":{"asOf":"2026-11-02T12:00:00Z","lines":[]}}"#.utf8)] {
            try serve(bytes)
            await data.load()
            #expect(data.state == .empty)
        }
    }

    @Test func offlineAndServerFailuresKeepShownContent() async throws {
        network.set(online: false)
        await data.load()
        #expect(data.state == .offline(nil))
        network.set(online: true)
        try serve(Fixtures.data("04", "error.internal"), status: 500)
        await data.refresh()
        #expect(data.state == .failed(.server))
        try serve(Fixtures.data("04", "goals.read"))
        await data.refresh()
        let content = data.state
        try serve(Fixtures.data("04", "error.internal"), status: 500)
        await data.refresh()
        #expect(data.state == content)
        network.set(online: false)
        await data.refresh()
        guard case let .content(kept) = content else { Issue.record("expected content"); return }
        #expect(data.state == .offline(kept))
    }

    /// DS-001: a slow or sleeping server, with the phone online, is never "offline".
    @Test(arguments: [URLError.Code.timedOut, .cannotConnectToHost]) func aServerThatDoesNotAnswerIsNotOffline(_ code: URLError.Code) async throws {
        StubProtocol.register(on: session) { _ in throw URLError(code) }
        await data.load()
        #expect(data.state == .failed(.unreachable), "nothing kept: it couldn't load")
        try serve(Fixtures.data("04", "goals.read"))
        await data.refresh()
        let content = data.state
        StubProtocol.register(on: session) { _ in throw URLError(code) }
        await data.refresh()
        #expect(content.read != nil && data.state == content, "what is shown stays, and nothing says offline")
        let again = LiveGoalsData(repository: repository)
        await again.load()
        #expect(again.state == content)
    }

    @Test func unknownEvidenceKindAndMultipleLinesKeepTheirOrder() async throws {
        let bytes = Data(
            #"{"read":{"asOf":"2026-11-02T12:00:00Z","lines":[{"key":"z","text":"  unchanged  ","guess":false,"basedOn":[{"kind":"future","at":"2026-11-01T12:00:00Z","text":"  excerpt  "}]},{"key":"a","text":"second","guess":true,"basedOn":[]}]}}"#
                .utf8
        )
        try serve(bytes)
        await data.load()
        guard case let .content(read) = data.state else { Issue.record("expected content"); return }
        #expect(read.lines.map(\.key) == ["z", "a"])
        #expect(read.lines[0].text == "  unchanged  ")
        #expect(read.lines[0].evidence[0].kind == "future")
        #expect(read.lines[0].evidence[0].text == "  excerpt  ")
    }

    @Test func newestAnswerWinsAndStopRefusesLateAnswersAndRequests() async throws {
        let held = HeldGoals()
        let live = LiveGoalsData(repository: held)
        let first = Task { await live.load() }
        try await settle { await held.count == 1 }
        let second = Task { await live.refresh() }
        try await settle { await held.count == 2 }
        let full = try Backend.Coding.decoder.decode(Backend.Goals.ReadOut.self, from: Fixtures.data("04", "goals.read"))
        await held.answer(1, with: full)
        await second.value
        let newest = live.state
        await held.answer(0, with: .init(read: nil))
        await first.value
        #expect(live.state == newest)
        let late = Task { await live.refresh() }
        try await settle { await held.count == 3 }
        await live.stop()
        await held.answer(2, with: full)
        await late.value
        await live.refresh()
        await live.load()
        #expect(live.state == .loading)
        #expect(await held.count == 3)
    }

    @Test func aLoadWaitingForMemoryCannotSupersedeANewerRefresh() async throws {
        let repository = HeldGoalsMemory()
        let live = LiveGoalsData(repository: repository)
        let old = Task { await live.load() }
        try await settle { await repository.waiting }
        await live.refresh()
        #expect(live.state == .empty)
        await repository.release()
        await old.value
        #expect(live.state == .empty)
        #expect(await repository.requests == 1)
    }

    private func settle(_ condition: () async -> Bool) async throws {
        for _ in 0 ..< 500 {
            if await condition() {
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("request did not arrive")
        throw CancellationError()
    }

    @Test func repositoryKeepsNewestAnswerAndErasesItOnClose() async throws {
        let client = ScriptedBackend()
        let full = try Backend.Coding.decoder.decode(Backend.Goals.ReadOut.self, from: Fixtures.data("04", "goals.read"))
        let empty = Backend.Goals.ReadOut(read: nil)
        client.script(Backend.Endpoints.GoalsRead.self, [.success(full), .success(empty)])
        let gate = Gate()
        client.hold(Backend.Endpoints.GoalsRead.self, behind: gate)
        let repository = Platform.Repositories.Goals(client: client)
        let old = Task { try await repository.read() }
        try await settle { gate.waiting == 1 }
        client.hold(Backend.Endpoints.GoalsRead.self, behind: nil)
        #expect(try await repository.read() == empty)
        gate.open()
        _ = try await old.value
        #expect(await repository.lastRead() == empty)
        await repository.close()
        #expect(await repository.lastRead() == nil)
        do {
            _ = try await repository.read()
            Issue.record("closed repository sent a read")
        } catch is CancellationError {
            #expect(client.sent(Backend.Endpoints.GoalsRead.self).count == 2)
        }
    }

    @Test func cancellationLeavesShownContentUnchanged() async throws {
        let client = ScriptedBackend()
        let full = try Backend.Coding.decoder.decode(Backend.Goals.ReadOut.self, from: Fixtures.data("04", "goals.read"))
        client.script(Backend.Endpoints.GoalsRead.self, [.success(full), .success(.init(read: nil))])
        let live = LiveGoalsData(repository: Platform.Repositories.Goals(client: client))
        await live.load()
        let shown = live.state
        let gate = Gate()
        client.hold(Backend.Endpoints.GoalsRead.self, behind: gate)
        let cancelled = Task { await live.refresh() }
        try await settle { gate.waiting == 1 }
        cancelled.cancel()
        await cancelled.value
        #expect(live.state == shown)
    }

    @Test func aKeptReadLoadsOfflineAndEmptyAnswersErasePreviousContent() async throws {
        try serve(Fixtures.data("04", "goals.read"))
        await data.load()
        let shown = try #require(data.state.read)
        network.set(online: false)
        let again = LiveGoalsData(repository: repository)
        await again.load()
        #expect(again.state == .offline(shown))
        network.set(online: true)
        try serve(Fixtures.data("04", "goals.read.empty"))
        await data.refresh()
        #expect(data.state == .empty)
        try serve(Fixtures.data("04", "error.internal"), status: 500)
        await data.refresh()
        #expect(data.state == .empty)
        network.set(online: false)
        await data.refresh()
        #expect(data.state == .offline(nil))
    }
}

private actor HeldGoals: Platform.Repositories.GoalsReading {
    private var waiting: [CheckedContinuation<Backend.Goals.ReadOut, any Error>] = []
    var count: Int {
        waiting.count
    }

    func close() {}
    func lastRead() -> Backend.Goals.ReadOut? { nil }
    func read() async throws -> Backend.Goals.ReadOut {
        try await withCheckedThrowingContinuation { waiting.append($0) }
    }

    func answer(_ index: Int, with value: Backend.Goals.ReadOut) { waiting[index].resume(returning: value) }
}

private actor HeldGoalsMemory: Platform.Repositories.GoalsReading {
    private var continuation: CheckedContinuation<Backend.Goals.ReadOut?, Never>?
    private(set) var requests = 0
    var waiting: Bool {
        continuation != nil
    }

    func close() {}

    func lastRead() async -> Backend.Goals.ReadOut? {
        await withCheckedContinuation { continuation = $0 }
    }

    func read() -> Backend.Goals.ReadOut {
        requests += 1
        return .init(read: nil)
    }

    func release() {
        continuation?.resume(returning: nil)
        continuation = nil
    }
}
