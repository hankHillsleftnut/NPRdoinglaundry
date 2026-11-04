import Foundation
@testable import Retrospect
import Testing

extension LiveYouDataTests {
    @Test func atRestReadsPortraitAndSourcesAndInventsNoQuestion() async throws {
        let data = live()
        network.set(online: false)
        #expect(await data.atRest() == .offline(nil))
        network.set(online: true)
        let portrait = try Fixtures.data("05", "portrait.empty")
        let sources = try Fixtures.data("06", "sources.minimal")
        StubProtocol.register(on: session) { request in
            (HTTPURLResponse.stub(request), request.url?.path == "/v2/you/portrait" ? portrait : sources)
        }
        let rest = try #require(await data.atRest().value)
        #expect(rest.questionAbout == nil)
        #expect(rest.sources.count == 1)
        #expect(StubProtocol.requests(on: session).map { $0.url?.path } == ["/v2/you/portrait", "/v2/sources"])
        network.set(online: false)
        #expect(await data.atRest() == .offline(rest))
    }

    @Test func resourceReadsKeepOfflineContentAndRespectGone() async throws {
        let data = live()
        let ref = Flows.NodeRef(kind: "answer", id: "fixture")
        network.set(online: false)
        #expect(await data.node(ref) == .offline(nil))
        #expect(await data.source(kind: "entry", id: "fixture") == .offline(nil))
        network.set(online: true)
        try serve("node.answer.guess")
        let node = try #require(await data.node(ref).value)
        try serve("source.record")
        let source = try #require(await data.source(kind: "entry", id: "fixture").value)
        network.set(online: false)
        #expect(await data.node(ref) == .offline(node))
        #expect(await data.source(kind: "entry", id: "fixture") == .offline(source))
        network.set(online: true)
        try serve("error.not_found", status: 404)
        #expect(await data.source(kind: "entry", id: "fixture") == .failed(.gone))
    }
}

extension LiveYouDataTests {
    @Test func serverFailureKeepsContentButFailsTheFirstLoad() async throws {
        let data = live()
        try serve("understanding")
        let kept = try #require(await data.whatIKnow().value)
        StubProtocol.register(on: session) { request in
            (HTTPURLResponse.stub(request, status: 500), Data("unavailable".utf8))
        }
        #expect(await data.whatIKnow() == .content(kept))
        #expect(await live().whatIKnow() == .failed(.server))
    }

    @Test func requestShapesKeepQueriesInTheBodyAndLogsUseTemplates() async throws {
        let client = Backend.Client(
            configuration: .resolve(.local, info: [:], isRelease: false), session: session,
            tokens: Tokens(), reachability: network, clock: TestClock(), log: Platform.Log.Recorder()
        )
        func check(_ endpoint: some Backend.Endpoint, path: String) async throws {
            let request = try await client.request(for: endpoint, token: "fixture-token")
            #expect(request.url?.path == path)
            #expect(request.url?.query == nil)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-token")
            #expect(Platform.Diagnostics.Route(endpoint.path).rawValue == endpoint.path.rawValue)
        }
        try await check(Backend.Endpoints.Portrait(), path: "/v2/you/portrait")
        try await check(Backend.Endpoints.Understanding(), path: "/v2/you/understanding")
        try await check(Backend.Endpoints.NodeByID(kind: "answer", id: "fixture-id"), path: "/v2/you/nodes/answer/fixture-id")
        try await check(Backend.Endpoints.SourceByID(kind: "saved", id: "fixture-id"), path: "/v2/you/sources/saved/fixture-id")
        try await check(Backend.Endpoints.SourcesList(), path: "/v2/sources")
        let key = UUID()
        let search = Backend.Endpoints.SearchYou(body: .init(query: "fixture question", clientSearchId: key), key: key)
        try await check(search, path: "/v2/you/search")
        let request = try await client.request(for: search, token: "fixture-token")
        #expect(request.value(forHTTPHeaderField: "Idempotency-Key") == key.uuidString.lowercased())
        let body = try Backend.Coding.decoder.decode(Backend.You.Search.Body.self, from: #require(request.httpBody))
        #expect(body.query == "fixture question")
        #expect(body.clientSearchId == key)
        #expect(search.timeout == .seconds(30))
        #expect(search.retry == .never)
        let verdict = Backend.Endpoints.ClaimVerdict(kind: "answer", id: "fixture-id", body: .init(verdict: .notRight, note: nil), key: key)
        try await check(verdict, path: "/v2/you/claims/answer/fixture-id/verdict")
        #expect(verdict.retry == .never)
        #expect(verdict.idempotencyKey == key)
        #expect(Backend.PathTemplate.youNodeByKindByID.rawValue == "/v2/you/nodes/:kind/:id")
    }

    /// The repository can finish after close; the live seam must still discard its answer.
    private actor HeldYou: Platform.Repositories.YouReading {
        private var waiting: [CheckedContinuation<Backend.You.Understanding, any Error>] = []
        private(set) var calls = 0
        func close() {}
        func atRest() async throws -> Flows.YouAtRest { throw CancellationError() }
        func node(_: Flows.NodeRef) async throws -> Backend.You.Node { throw CancellationError() }
        func source(kind _: String, id _: String) async throws -> Backend.You.Source { throw CancellationError() }
        func understanding() async throws -> Backend.You.Understanding {
            calls += 1
            return try await withCheckedThrowingContinuation { waiting.append($0) }
        }

        func reply(_ index: Int, _ value: Backend.You.Understanding) { waiting[index].resume(returning: value) }
    }

    private func waitForCalls(_ count: Int, on held: HeldYou) async throws {
        for _ in 0 ..< 500 {
            if await held.calls == count {
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(await held.calls == count, "held read did not start")
    }

    @Test func aClosedPersonsHeldAnswerNeverLandsOnEitherPerson() async throws {
        let held = HeldYou()
        let a = LiveYouData(repository: held)
        let loading = Task { await a.whatIKnow() }
        try await waitForCalls(1, on: held)
        await a.stop()
        let b = live()
        try serve("understanding.dayone")
        let bState = await b.whatIKnow()
        let wire = try YouWordsTests.payload(Backend.Endpoints.Understanding.Found.self, "understanding").understanding
        await held.reply(0, wire)
        #expect(await loading.value == .loading)
        #expect(a.understandingState == .loading)
        #expect(b.understandingState == bState)
        #expect(bState.value?.areas.allSatisfy(\.answers.isEmpty) == true)
        await a.refresh()
        #expect(await held.calls == 1)
    }

    @Test func latestReadWinsEvenWhenTheOldOneReturnsLast() async throws {
        let held = HeldYou()
        let data = LiveYouData(repository: held)
        let first = Task { await data.whatIKnow() }
        try await waitForCalls(1, on: held)
        let second = Task { await data.whatIKnow() }
        try await waitForCalls(2, on: held)
        let empty = try YouWordsTests.payload(Backend.Endpoints.Understanding.Found.self, "understanding.dayone").understanding
        await held.reply(1, empty)
        _ = await second.value
        let full = try YouWordsTests.payload(Backend.Endpoints.Understanding.Found.self, "understanding").understanding
        await held.reply(0, full)
        _ = await first.value
        #expect(data.understandingState == .content(Flows.YouWords.understanding(empty)))
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LiveYouDataTests {
    private struct Tokens: Backend.TokenProviding {
        func accessToken() async throws -> String { "fixture-token" }
        func refreshAfterUnauthorized(failedToken _: String) async throws -> String { "fixture-token" }
    }

    let session = URLSession.stubbed()
    let network = ManualReachability()

    private func live() -> LiveYouData {
        let client = Backend.Client(
            configuration: .resolve(.local, info: [:], isRelease: false), session: session,
            tokens: Tokens(), reachability: network, clock: TestClock(), log: Platform.Log.Recorder()
        )
        return LiveYouData(repository: Platform.Repositories.You(client: client))
    }

    private func serve(_ name: String, status: Int = 200, folder: String = "05") throws {
        let bytes = try Fixtures.data(folder, name)
        StubProtocol.register(on: session) { request in
            (HTTPURLResponse.stub(request, status: status), bytes)
        }
    }

    @Test func understandingAndDayOneAreContent() async throws {
        let data = live()
        try serve("understanding")
        let known = try #require(await data.whatIKnow().value)
        #expect(known.areas.map(\.id) == ["who", "want", "do", "attention", "people", "how", "inTheWay", "speak"])
        #expect(known.changedThisWeek == 2)
        #expect(known.areas[1].answers.map(\.answer) == ["to run the half in march", "evening runs, in october"])
        #expect(known.areas[1].answers.map(\.howSure.level) == [4, 3])
        #expect(known.areas[1].answers.map(\.restsOn) == [3, 2])
        #expect(known.areas[4].answers.count == 1)
        #expect(known.areas.filter { $0.quietLine != nil }.count == 6)
        try serve("understanding.dayone")
        let empty = try #require(await data.whatIKnow().value)
        #expect(empty.areas.count == 8)
        #expect(empty.areas.allSatisfy { $0.answers.isEmpty && $0.quietLine != nil })
        #expect(empty.changedThisWeek == nil)
    }

    @Test func nodeAndSourceAndGone() async throws {
        let data = live()
        try serve("node.answer.guess")
        let ref = Flows.NodeRef(kind: "answer", id: "claim")
        let node = try #require(await data.node(ref).value)
        #expect(node.belief == "the job decision")
        #expect(node.meta.hasPrefix("just a hunch · from 2 things · moved "))
        #expect(node.restsOn.map(\.kind) == [.yourWords, .yourWords])
        #expect(node.restsOn.first?.words == "can't stop thinking about the offer")
        #expect(node.canConfirm)
        try serve("error.not_found", status: 404)
        #expect(await data.node(ref) == .failed(.gone))
        try serve("source.record")
        let source = try #require(await data.source(kind: "entry", id: "record").value)
        #expect(source.words == "board prep until 8")
        #expect(source.meta == "calendar · 20 oct")
        #expect(source.supports.isEmpty)
    }

    @Test func offlineKeepsShownAndStopErasesIt() async throws {
        let data = live()
        network.set(online: false)
        #expect(await data.whatIKnow() == .offline(nil))
        network.set(online: true)
        try serve("understanding")
        let kept = try #require(await data.whatIKnow().value)
        network.set(online: false)
        #expect(await data.whatIKnow() == .offline(kept))
        await data.stop()
        let count = StubProtocol.requests(on: session).count
        await data.refresh()
        #expect(await data.whatIKnow() == .loading)
        #expect(StubProtocol.requests(on: session).count == count)
    }

    @Test func askSendsNothing() async {
        let data = live()
        #expect(await data.ask("fixture question") == .failure(.unavailable))
        #expect(StubProtocol.requests(on: session).isEmpty)
        #expect(Backend.Endpoints.Portrait().path == .youPortrait)
    }
}

extension LiveYouDataTests {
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
        let stack: Platform.PersonStack

        init(user: String, session: URLSession = .stubbed(), sender: (any Store.OutboxSending)? = nil) throws {
            self.session = session
            let network = network
            let client = Backend.Client(
                configuration: .resolve(.local, info: ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "42"], isRelease: false),
                session: session, tokens: Tokens(), reachability: network, clock: TestClock(), log: Platform.Log.Recorder()
            )
            let environment = Platform.AppEnvironment.preview()
            stack = try Platform.PersonStack.open(
                database: Store.LocalDatabase.inMemory(ownerUserID: user), userID: user,
                using: .init(client: client, session: environment.session, reachability: network, log: environment.log),
                sender: sender
            )
        }

        func serve(_ name: String) throws {
            let body = try Fixtures.data("05", name)
            StubProtocol.register(on: session) { request in (HTTPURLResponse.stub(request), body) }
        }

        func requests(to path: String) -> Int {
            StubProtocol.requests(on: session).filter { $0.url?.path == path }.count
        }
    }

    private final class HeldSender: Store.OutboxSending, @unchecked Sendable {
        private let lock = NSLock()
        private var released = false
        private var waiters: [CheckedContinuation<Void, Never>] = []

        var held: Int {
            lock.withLock { waiters.count }
        }

        func release() {
            let resumed: [CheckedContinuation<Void, Never>] = lock.withLock {
                released = true
                defer { waiters = [] }
                return waiters
            }
            resumed.forEach { $0.resume() }
        }

        func send(_ item: Store.OutboxRow) async throws -> Store.OutboxSendResult {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let open: Bool = lock.withLock {
                    if released {
                        return true
                    }
                    waiters.append(continuation)
                    return false
                }
                if open {
                    continuation.resume()
                }
            }
            return Store.OutboxSendResult(serverID: "server-\(item.id)", reading: .waiting)
        }
    }

    private func settle(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0 ..< 500 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition(), "held request did not settle")
    }

    @Test func personStacksUseFreshStoresAndDiscardTheClosedPersonsLateRead() async throws {
        let held = try HoldingProtocol.session(answering: Fixtures.data("05", "understanding"))
        let a = try World(user: "fixture-person-a", session: held.session)
        let loading = Task { await a.stack.youData.whatIKnow() }
        try await settle { HoldingProtocol.held(held.id) == 1 }
        await a.stack.close()
        let b = try World(user: "fixture-person-b")
        try b.serve("understanding.dayone")
        let expected = await b.stack.youData.whatIKnow()
        #expect(expected.value?.areas.count == 8)
        #expect(expected.value?.areas.allSatisfy(\.answers.isEmpty) == true)
        HoldingProtocol.release(held.id)
        #expect(await loading.value == .loading)
        #expect(a.stack.youData.understandingState == .loading)
        #expect(b.stack.youData.understandingState == expected)
        await b.stack.close()
    }

    @Test func mountedModelsKeepTheNewPersonsAreasAfterALateAnswer() async throws {
        let held = try HoldingProtocol.session(answering: Fixtures.data("05", "understanding"))
        let a = try World(user: "fixture-mount-a", session: held.session)
        let aRoot = LiveYouRoot.makeModel(data: a.stack.youData)
        let aKnown = WhatIKnowModel(data: a.stack.youData)
        let loading = Task { await aKnown.load() }
        try await settle { HoldingProtocol.held(held.id) == 1 }
        await a.stack.close()

        let b = try World(user: "fixture-mount-b")
        let bRoot = LiveYouRoot.makeModel(data: b.stack.youData)
        #expect(aRoot !== bRoot)
        #expect(!bRoot.showsAsk)
        try b.serve("understanding.dayone")
        let bKnown = WhatIKnowModel(data: b.stack.youData)
        await bKnown.load()
        let expected = try YouWordsTests.payload(Backend.Endpoints.Understanding.Found.self, "understanding.dayone").understanding
        #expect(bKnown.state == .content(Flows.YouWords.understanding(expected)))
        #expect(expected.areas.count == 8)

        HoldingProtocol.release(held.id)
        await loading.value
        #expect(aKnown.state == .loading)
        #expect(bKnown.state == .content(Flows.YouWords.understanding(expected)))
        #expect(b.stack.youData.understandingState.value?.areas.allSatisfy { $0.answers.isEmpty && $0.quietLine != nil } == true)
        await b.stack.close()
    }

    @Test func personStackStopsYouBeforeWaitingForTheOutbox() async throws {
        let sender = HeldSender()
        let world = try World(user: "fixture-person", sender: sender)
        try world.serve("understanding")
        #expect(await world.stack.youData.whatIKnow().value != nil)
        try await world.stack.outbox.enqueueEntry(#require(Store.EntryDraft(kind: .typed, text: "fixture words", createdAt: Date())))
        try await settle { sender.held > 0 }
        let closed = Platform.Box(false)
        let closing = Task {
            await world.stack.close()
            closed.value = true
        }
        for _ in 0 ..< 500 where await !world.stack.outbox.stopped {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await world.stack.outbox.stopped)
        #expect(!closed.value)
        #expect(world.stack.youData.understandingState == .loading)
        let before = StubProtocol.requests(on: world.session).count
        await world.stack.youData.refresh()
        #expect(StubProtocol.requests(on: world.session).count == before)
        sender.release()
        await closing.value
        #expect(closed.value)
    }
}
