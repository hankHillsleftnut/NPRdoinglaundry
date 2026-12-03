import Foundation
@testable import Retrospect
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LiveAccountDataTests {
    private struct Tokens: Backend.TokenProviding {
        func accessToken() async throws -> String { "token" }
        func refreshAfterUnauthorized(failedToken _: String) async throws -> String { "token" }
    }

    private struct AppleFixture: Decodable {
        struct Deletion: Decodable {
            let needsAppleConfirmation: Bool
        }

        let memberSince: Date
        let briefEnabled: Bool
        let deletion: Deletion
    }

    private let session = URLSession.stubbed()
    private let network = ManualReachability()
    private let log = Platform.Log.Recorder()
    private let diagnostics = DiagnosticsSpy()
    private let client: Backend.Client
    private let repository: Platform.Repositories.Account
    private let data: LiveAccountData

    init() {
        client = Backend.Client(
            configuration: .resolve(.local, info: [:], isRelease: false), session: session, tokens: Tokens(),
            reachability: network, clock: TestClock(), jitter: { _ in .zero }, log: log, diagnostics: diagnostics
        )
        repository = Platform.Repositories.Account(client: client)
        data = LiveAccountData(repository: repository)
    }

    private func serve(_ body: Data, status: Int = 200) {
        StubProtocol.register(on: session) { request in
            (HTTPURLResponse.stub(request, status: status), body)
        }
    }

    private var requests: [URLRequest] {
        StubProtocol.requests(on: session).filter { $0.url?.path == "/v2/account" }
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        while !condition() {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private static func payload(_ body: Data) throws -> Data {
        let envelope = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        return try JSONSerialization.data(withJSONObject: #require(envelope["data"]))
    }

    private static func changed(_ body: Data, key: String, value: Any) throws -> Data {
        var envelope = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        var account = try #require(envelope["data"] as? [String: Any])
        account[key] = value
        envelope["data"] = account
        return try JSONSerialization.data(withJSONObject: envelope)
    }

    @Test func appleAndMinimalFixturesAreContent() async throws {
        let body = try Fixtures.data("06", "account.apple")
        let expected = try JSONDecoder.contract.decode(AppleFixture.self, from: Self.payload(body))
        serve(body)
        let reader: any Flows.AccountData = data
        await reader.load()
        let account = try #require(data.state.account)
        #expect(data.state == .content(account))
        #expect(account.signedInWith == .apple)
        #expect(account.memberSince == expected.memberSince)
        #expect(account.briefEnabled == expected.briefEnabled)
        #expect(account.needsAppleConfirmation == expected.deletion.needsAppleConfirmation)
        #expect(account.plan == nil)
        #expect(String(describing: data.state) == "content")

        try serve(Self.changed(body, key: "signedInWith", value: "future-provider"))
        await data.refresh()
        #expect(data.state.account?.signedInWith == .unknown)
        try serve(Fixtures.data("06", "account.minimal"))
        await data.refresh()
        let minimal = try #require(data.state.account)
        #expect(data.state == .content(minimal))
        #expect(minimal.memberSince == nil && minimal.briefEnabled == false && minimal.plan == nil)
    }

    @Test func offlineKeepsTheShownAccountOrNothingOnFirstLoad() async throws {
        network.set(online: false)
        await data.load()
        #expect(data.state == .offline(nil))
        network.set(online: true)
        try serve(Fixtures.data("06", "account.apple"))
        await data.load()
        let kept = try #require(data.state.account)
        network.set(online: false)
        await data.refresh()
        #expect(data.state == .offline(kept))
        let again = LiveAccountData(repository: repository)
        await again.load()
        #expect(again.state == .offline(kept))
    }

    /// DS-001: a slow or sleeping server, with the phone online, is never "offline".
    @Test(arguments: [URLError.Code.timedOut, .cannotConnectToHost]) func aServerThatDoesNotAnswerIsNotOffline(_ code: URLError.Code) async throws {
        StubProtocol.register(on: session) { _ in throw URLError(code) }
        await data.load()
        #expect(data.state == .failed(.unreachable), "nothing kept: it couldn't load")
        #expect(DailyBriefV0Page.loadLine(for: data.state) != DailyBriefV0Page.offlineNotLoaded)
        try serve(Fixtures.data("06", "account.apple"))
        await data.load()
        let kept = try #require(data.state.account)
        StubProtocol.register(on: session) { _ in throw URLError(code) }
        await data.refresh()
        #expect(data.state == .content(kept), "what is shown stays, and nothing says offline")
        let again = LiveAccountData(repository: repository)
        await again.load()
        #expect(again.state == .content(kept))
    }

    @Test func serverFailureKeepsContentAndFailsOnlyAnEmptyPage() async throws {
        try serve(Fixtures.data("06", "account.apple"))
        await data.load()
        let kept = try #require(data.state.account)
        try serve(Fixtures.data("00", "error.internal"), status: 500)
        await data.refresh()
        #expect(data.state == .content(kept))
        let fresh = LiveAccountData(repository: Platform.Repositories.Account(client: client))
        await fresh.load()
        #expect(fresh.state == .failed(.server))
    }

    @Test func stopRejectsAHeldAnswerAndSendsNothingMore() async throws {
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let body = try Fixtures.data("06", "account.apple")
        StubProtocol.register(on: session) { request in
            _ = release.wait(timeout: .now() + 20)
            return (HTTPURLResponse.stub(request, status: 200), body)
        }
        let loading = Task { await data.load() }
        try await waitUntil { requests.count == 1 }
        await data.stop()
        release.signal()
        await loading.value
        #expect(data.state == .loading)
        #expect(await repository.lastAccount() == nil)
        await data.refresh()
        await data.load()
        #expect(requests.count == 1)
    }

    @Test func aRefusalKeepsShownContentEvenAfterGoingOffline() async throws {
        try serve(Fixtures.data("06", "account.apple"))
        await data.load()
        let kept = try #require(data.state.account)
        network.set(online: false)
        await data.refresh()
        network.set(online: true)
        try serve(Fixtures.data("00", "error.not_found"), status: 404)
        await data.refresh()
        #expect(data.state == .content(kept))
        let fresh = LiveAccountData(repository: Platform.Repositories.Account(client: client))
        await fresh.load()
        #expect(fresh.state == .failed(.notFound))
    }

    @Test func anOlderAnswerNeverReplacesANewerShownOrKeptAccount() async throws {
        let backend = ScriptedBackend()
        let gate = Gate()
        defer { gate.open() }
        let older = try JSONDecoder.contract.decode(Backend.Account.self, from: Self.payload(Fixtures.data("06", "account.apple")))
        let newer = try JSONDecoder.contract.decode(Backend.Account.self, from: Self.payload(Fixtures.data("06", "account.minimal")))
        backend.script(Backend.Endpoints.AccountSummary.self, [.success(older), .success(newer)])
        backend.hold(Backend.Endpoints.AccountSummary.self, behind: gate)
        let repository = Platform.Repositories.Account(client: backend)
        let data = LiveAccountData(repository: repository)
        let first = Task { await data.refresh() }
        try await waitUntil { gate.waiting == 1 }
        backend.hold(Backend.Endpoints.AccountSummary.self, behind: nil)
        await data.refresh()
        #expect(data.state == .content(Flows.Account(newer)))
        gate.open()
        await first.value
        #expect(data.state == .content(Flows.Account(newer)))
        #expect(await repository.lastAccount() == newer)
    }

    @Test func cancellationLeavesShownContentAlone() async throws {
        let backend = ScriptedBackend()
        let gate = Gate()
        defer { gate.open() }
        let account = try JSONDecoder.contract.decode(Backend.Account.self, from: Self.payload(Fixtures.data("06", "account.apple")))
        backend.script(Backend.Endpoints.AccountSummary.self, [.success(account), .success(account)])
        let repository = Platform.Repositories.Account(client: backend)
        let data = LiveAccountData(repository: repository)
        await data.load()
        let shown = data.state
        backend.hold(Backend.Endpoints.AccountSummary.self, behind: gate)
        let refreshing = Task { await data.refresh() }
        try await waitUntil { gate.waiting == 1 }
        refreshing.cancel()
        await refreshing.value
        #expect(data.state == shown)
        #expect(await repository.lastAccount() == account)
    }

    @Test func briefSaveIsOptimisticRollsBackAndNeverCrossesSessions() async throws {
        typealias SetBrief = Backend.Endpoints.SetBriefEnabled
        let body = try Self.changed(Fixtures.data("06", "account.apple"), key: "briefEnabled", value: true)
        let account = try JSONDecoder.contract.decode(Backend.Account.self, from: Self.payload(body))
        let backend = ScriptedBackend()
        let gate = Gate()
        defer { gate.open() }
        backend.script(Backend.Endpoints.AccountSummary.self, [.success(account)])
        backend.script(SetBrief.self, [.success(.init(enabled: false))])
        let repository = Platform.Repositories.Account(client: backend)
        let data = LiveAccountData(repository: repository)
        await data.load()
        backend.hold(SetBrief.self, behind: gate)
        let saving = Task { try await data.setBrief(enabled: false) }
        try await waitUntil { gate.waiting == 1 }
        #expect(data.state.account?.briefEnabled == false)
        #expect(backend.sent(SetBrief.self).count == 1)
        #expect(backend.sent(SetBrief.self).first?.body?.enabled == false)
        gate.open()
        try await saving.value
        #expect(data.state.account?.briefEnabled == false)
        #expect(await repository.lastAccount()?.briefEnabled == false)

        backend.hold(SetBrief.self, behind: nil)
        backend.script(SetBrief.self, [.success(.init(enabled: true)), .failure(.init(.internal))])
        try await data.setBrief(enabled: false)
        #expect(data.state.account?.briefEnabled == true)
        await #expect(throws: Backend.Failure(.internal)) { try await data.setBrief(enabled: false) }
        #expect(data.state.account?.briefEnabled == true)
        #expect(await repository.lastAccount()?.briefEnabled == true)

        serve(body)
        await self.data.load()
        network.set(online: false)
        await self.data.refresh()
        let sent = StubProtocol.requests(on: session).count
        await #expect(throws: Backend.Failure(.offline)) { try await self.data.setBrief(enabled: false) }
        #expect(self.data.state.account?.briefEnabled == true)
        #expect(StubProtocol.requests(on: session).count == sent)
        network.set(online: true)
        await self.data.refresh()
        try serve(Fixtures.data("00", "error.internal"), status: 500)
        await #expect(throws: Backend.Failure(.internal)) { try await self.data.setBrief(enabled: false) }
        #expect(self.data.state.account?.briefEnabled == true)
        #expect(StubProtocol.requests(on: session).filter { $0.url?.path == "/v2/briefs/enabled" }.count == 1)

        let held = Gate()
        defer { held.open() }
        backend.script(SetBrief.self, [.success(.init(enabled: false))])
        backend.hold(SetBrief.self, behind: held)
        let late = Task { try? await data.setBrief(enabled: false) }
        try await waitUntil { held.waiting == 1 }
        await data.stop()
        let count = backend.sent(SetBrief.self).count
        _ = try? await data.setBrief(enabled: true)
        #expect(backend.sent(SetBrief.self).count == count)
        #expect(await repository.lastAccount() == nil)
        held.open()
        await late.value
        #expect(data.state == .loading)
        #expect(await repository.lastAccount() == nil)

        let (sessionA, holdA) = HoldingProtocol.session(answering: body)
        defer { HoldingProtocol.release(holdA) }
        let clientA = Backend.Client(
            configuration: .resolve(.local, info: [:], isRelease: false), session: sessionA, tokens: Tokens(),
            reachability: network, clock: TestClock(), log: log
        )
        let stackA = try open("person-a", client: clientA)
        let loadingA = Task { await stackA.accountData.load() }
        try await waitUntil { HoldingProtocol.held(holdA) == 1 }
        HoldingProtocol.release(holdA)
        await loadingA.value
        let savingA = Task { try? await stackA.accountData.setBrief(enabled: false) }
        try await waitUntil { HoldingProtocol.held(holdA) == 1 }
        #expect(stackA.accountData.state.account?.briefEnabled == false)
        await stackA.close()
        let stackB = try open("person-b")
        serve(body)
        await stackB.accountData.load()
        #expect(stackB.accountData.state.account?.briefEnabled == true)
        HoldingProtocol.answer(holdA, with: Data(#"{"success":true,"data":{"enabled":false}}"#.utf8))
        HoldingProtocol.release(holdA)
        await savingA.value
        #expect(stackA.accountData.state == .loading)
        #expect(stackB.accountData.state.account?.briefEnabled == true)
        await stackB.close()
    }

    private static func account(brief: Bool) throws -> Backend.Account {
        let body = try changed(Fixtures.data("06", "account.apple"), key: "briefEnabled", value: brief)
        return try JSONDecoder.contract.decode(Backend.Account.self, from: payload(body))
    }

    @Test func aSaveIsTriedAfterAnOfflineReadOnceTheConnectionIsBack() async throws {
        typealias SetBrief = Backend.Endpoints.SetBriefEnabled
        let backend = ScriptedBackend()
        let account = try Self.account(brief: true)
        backend.script(Backend.Endpoints.AccountSummary.self, [.success(account), .failure(.init(.offline))])
        backend.script(SetBrief.self, [.failure(.init(.offline)), .success(.init(enabled: false))])
        let data = LiveAccountData(repository: Platform.Repositories.Account(client: backend))
        await data.load()
        await data.refresh()
        let offline = data.state
        #expect(offline == .offline(Flows.Account(account)))
        await #expect(throws: Backend.Failure(.offline)) { try await data.setBrief(enabled: false) }
        #expect(backend.sent(SetBrief.self).count == 1)
        #expect(data.state == offline)
        try await data.setBrief(enabled: false)
        #expect(backend.sent(SetBrief.self).count == 2)
        #expect(data.state.account?.briefEnabled == false)
        #expect(data.state == .content(data.state.account ?? Flows.Account(account)))
    }

    @Test func aReadStartedDuringASaveNeverOverwritesTheSavedValue() async throws {
        typealias SetBrief = Backend.Endpoints.SetBriefEnabled
        let backend = ScriptedBackend()
        let on = try Self.account(brief: true)
        let held = Gate()
        defer { held.open() }
        backend.script(Backend.Endpoints.AccountSummary.self, [.success(on), .success(on), .success(on)])
        backend.script(SetBrief.self, [.success(.init(enabled: false))])
        let repository = Platform.Repositories.Account(client: backend)
        let data = LiveAccountData(repository: repository)
        await data.load()
        backend.hold(SetBrief.self, behind: held)
        let saving = Task { try await data.setBrief(enabled: false) }
        try await waitUntil { held.waiting == 1 }
        await data.refresh()
        #expect(data.state.account?.briefEnabled == false)
        #expect(await repository.lastAccount()?.briefEnabled == false)
        held.open()
        try await saving.value
        #expect(data.state.account?.briefEnabled == false)
        // A read that started before the save landed and answered after it carries the old value too.
        let slow = Gate()
        defer { slow.open() }
        backend.hold(Backend.Endpoints.AccountSummary.self, behind: slow)
        let reading = Task { await data.refresh() }
        try await waitUntil { slow.waiting == 1 }
        backend.hold(SetBrief.self, behind: nil)
        backend.script(SetBrief.self, [.success(.init(enabled: true))])
        try await data.setBrief(enabled: true)
        slow.open()
        await reading.value
        #expect(data.state.account?.briefEnabled == true)
        #expect(await repository.lastAccount()?.briefEnabled == true)
    }

    @Test func aRefusedSaveGoesBackToTheConfirmedValueEvenAfterAReadFailedMeanwhile() async throws {
        typealias SetBrief = Backend.Endpoints.SetBriefEnabled
        let backend = ScriptedBackend()
        let held = Gate()
        defer { held.open() }
        try backend.script(Backend.Endpoints.AccountSummary.self, [.success(Self.account(brief: true)), .failure(.init(.offline))])
        backend.script(SetBrief.self, [.failure(.init(.internal))])
        let data = LiveAccountData(repository: Platform.Repositories.Account(client: backend))
        await data.load()
        backend.hold(SetBrief.self, behind: held)
        let saving = Task { try await data.setBrief(enabled: false) }
        try await waitUntil { held.waiting == 1 }
        await data.refresh()
        #expect(data.state.account?.briefEnabled == false)
        held.open()
        await #expect(throws: Backend.Failure(.internal)) { try await saving.value }
        #expect(data.state.account?.briefEnabled == true)
    }

    @Test func savesFromSeveralPageVisitsReachTheServerInOrderAndEndOnTheLastChoice() async throws {
        typealias SetBrief = Backend.Endpoints.SetBriefEnabled
        let backend = ScriptedBackend()
        let held = Gate()
        defer { held.open() }
        try backend.script(Backend.Endpoints.AccountSummary.self, [.success(Self.account(brief: true))])
        backend.script(SetBrief.self, [.success(.init(enabled: false)), .success(.init(enabled: true))])
        backend.hold(SetBrief.self, behind: held)
        let repository = Platform.Repositories.Account(client: backend)
        let first = LiveAccountData(repository: repository)
        await first.load()
        let firstSave = Task { try await first.setBrief(enabled: false) }
        try await waitUntil { held.waiting == 1 }
        // The person goes back and opens the page again before the first save has answered.
        let second = LiveAccountData(repository: repository)
        await second.load()
        let secondSave = Task { try await second.setBrief(enabled: true) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(backend.sent(SetBrief.self).map { $0.body?.enabled } == [false])
        held.open()
        try await firstSave.value
        try await secondSave.value
        #expect(backend.sent(SetBrief.self).map { $0.body?.enabled } == [false, true])
        #expect(await repository.lastAccount()?.briefEnabled == true)
        #expect(second.state.account?.briefEnabled == true)
    }

    private func open(
        _ userID: String, client: Backend.Client? = nil, sender: (any Store.OutboxSending)? = nil
    ) throws -> Platform.PersonStack {
        let environment = Platform.AppEnvironment.preview()
        return try Platform.PersonStack.open(
            database: Store.LocalDatabase.inMemory(ownerUserID: userID), userID: userID,
            using: .init(client: client ?? self.client, session: environment.session, reachability: network, log: log), sender: sender
        )
    }

    /// Parks every request on its session and answers only when released. It never blocks a thread (a blocked
    /// handler would stall CFNetwork's one shared custom-protocol thread and every other session with it).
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

        static func answer(_ id: String, with body: Data) {
            lock.withLock { bodies[id] = body }
        }

        static func held(_ id: String) -> Int {
            lock.withLock { parked[id]?.count ?? 0 }
        }

        static func release(_ id: String) {
            let (waiting, body) = lock.withLock { (parked.removeValue(forKey: id) ?? [], bodies[id] ?? Data()) }
            for item in waiting {
                DispatchQueue.global().async {
                    item.client?.urlProtocol(item, didReceive: HTTPURLResponse.stub(item.request), cacheStoragePolicy: .notAllowed)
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

    @Test func twoStacksNeverShareALateAccount() async throws {
        let bodyA = try Fixtures.data("06", "account.apple")
        let (sessionA, holdA) = HoldingProtocol.session(answering: bodyA)
        defer { HoldingProtocol.release(holdA) }
        let clientA = Backend.Client(
            configuration: .resolve(.local, info: [:], isRelease: false), session: sessionA, tokens: Tokens(),
            reachability: network, clock: TestClock(), log: log
        )
        let stackA = try open("person-a", client: clientA)
        let loadingA = Task { await stackA.accountData.load() }
        try await waitUntil { HoldingProtocol.held(holdA) == 1 }
        await stackA.close()

        let original = try JSONDecoder.contract.decode(Backend.Account.self, from: Self.payload(bodyA))
        let dateB = try #require(original.memberSince).addingTimeInterval(86400)
        let bodyB = try Self.changed(bodyA, key: "memberSince", value: dateB.ISO8601Format())
        let sessionB = URLSession.stubbed()
        StubProtocol.register(on: sessionB) { request in
            (HTTPURLResponse.stub(request, status: 200), bodyB)
        }
        let clientB = Backend.Client(
            configuration: .resolve(.local, info: [:], isRelease: false), session: sessionB, tokens: Tokens(),
            reachability: network, clock: TestClock(), log: log
        )
        let stackB = try open("person-b", client: clientB)
        await stackB.accountData.load()
        let shownB = try #require(stackB.accountData.state.account)
        #expect(shownB.memberSince == dateB)
        HoldingProtocol.release(holdA)
        await loadingA.value
        #expect(stackA.accountData.state == .loading)
        #expect(stackB.accountData.state == .content(shownB))
        await stackB.close()
    }

    @Test func stackStopsAccountBeforeWaitingForTheOutbox() async throws {
        let sender = HeldSender()
        defer { sender.release() }
        let stack = try open("person-a", sender: sender)
        try serve(Fixtures.data("06", "account.apple"))
        await stack.accountData.load()
        #expect(stack.accountData.state.account != nil)
        try await stack.outbox.enqueueEntry(#require(Store.EntryDraft(kind: .typed, text: "fixture entry", createdAt: Date())))
        try await waitUntil { sender.held > 0 }
        let closed = Platform.Box(false)
        let closing = Task {
            await stack.close()
            closed.value = true
        }
        while await !stack.outbox.stopped {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(!closed.value)
        #expect(stack.accountData.state == .loading)
        let sent = requests.count
        await stack.accountData.refresh()
        #expect(requests.count == sent)
        sender.release()
        await closing.value
    }

    @Test func requestShapeAndReportPrivacy() async throws {
        try serve(Fixtures.data("06", "account.apple"))
        await data.load()
        let request = try #require(requests.first)
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token")
        #expect(request.httpBody == nil && request.httpBodyStream == nil)
        #expect(Backend.Endpoints.AccountSummary().retry == .read())
        #expect(Backend.unrecordedPaths.contains(.account))
        await client.recordsSettled()
        #expect(diagnostics.count == 0)
    }

    private final class DiagnosticsSpy: Platform.Diagnostics.Sink, @unchecked Sendable {
        private let lock = NSLock()
        private var recorded = 0
        let generation = 0

        var count: Int {
            lock.withLock { recorded }
        }

        func record(_: Platform.Diagnostics.Record) async {
            lock.withLock { recorded += 1 }
        }

        func record(_ record: Platform.Diagnostics.Record, startedIn _: Int) async {
            await self.record(record)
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
            let resumed = lock.withLock {
                released = true
                defer { waiters = [] }
                return waiters
            }
            resumed.forEach { $0.resume() }
        }

        func send(_ item: Store.OutboxRow) async throws -> Store.OutboxSendResult {
            await withCheckedContinuation { continuation in
                let open = lock.withLock {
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
}
