import Foundation
@testable import Retrospect
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LiveSourcesDataTests {
    typealias Listed = Backend.Endpoints.GetSources.Listed
    private let backend = ScriptedBackend()
    private let network = ManualReachability()
    private let signIn = LiveConnectDataTests.ScriptedSignIn()
    private let now = Date(timeIntervalSince1970: 1_729_339_200)

    private func fixture(_ name: String = "sources") throws -> Listed {
        try JSONDecoder.contract.decode(Backend.Envelope<Listed>.self, from: Fixtures.data("06", name)).data
    }

    private func make(_ connectors: [any OnDeviceConnector] = []) -> (LiveSourcesData, LiveConnectData) {
        let connect = LiveConnectData(client: backend, signIn: signIn, reachability: network, deviceConnectors: connectors)
        return (LiveSourcesData(client: backend, connect: connect, reachability: network, now: { now }), connect)
    }

    @Test func refreshPreservesServerOrderAndWords() async throws {
        let list = try Listed(sources: fixture().sources + [
            .init(id: "future_source", name: "future source", place: .account, status: .unknown),
        ])
        backend.script(Backend.Endpoints.GetSources.self, [.success(list)])
        let (data, _) = make()
        await data.refresh()
        let visible = list.sources.filter { ["google_calendar", "healthkit", "youtube", "google_docs"].contains($0.id) }
        #expect(data.sources.map(\.id) == visible.map(\.id))
        #expect(data.sources.first { $0.status == .needsYou }?.purpose == "stopped reading on monday")
        #expect(data.source("google_calendar")?.status == .connected)
        #expect(data.source("healthkit")?.status == .syncing)
        #expect(data.source("google_docs")?.status == .notConnected)
        for (row, source) in zip(data.sources, visible) {
            #expect(row.name == source.name && row.reads == source.reads && row.helpsMeSee == source.helpsMeSee)
            #expect(row.symbol == LiveConnectData.symbol(for: source.id))
            #expect(row.lastRead == LastRead.words(from: source.lastReadAt, now: now, calendar: .current))
        }
        try backend.script(Backend.Endpoints.GetSources.self, [.success(fixture("sources.minimal"))])
        await data.refresh()
        #expect(data.sources.allSatisfy { $0.lastRead == nil })
    }

    @Test func missingDoorsAndStopSendNothing() async {
        let (data, _) = make()
        #expect(data.capabilities == Flows.SourcesCapabilities(canSync: false, canDisconnect: false, canDeleteData: false))
        await data.sync("google_calendar")
        await data.disconnect("google_calendar")
        await data.deleteData(of: "google_calendar")
        data.stop()
        await data.refresh()
        await data.connect("google_calendar")
        #expect(backend.sent.isEmpty)
    }

    private struct Phone: OnDeviceConnector {
        let sourceID = "healthkit"
        func connect() async -> OnDeviceResult { .denied }
    }

    @Test func onlySupportedDisconnectedRowsOfferConnect() async {
        let list = Listed(sources: [
            .init(id: "chatgpt", name: "chatgpt", place: .file, status: .notConnected),
            .init(id: "healthkit", name: "health", place: .onPhone, status: .notConnected),
            .init(id: "google_calendar", name: "calendar", place: .account, status: .notConnected),
            .init(id: "spotify", name: "spotify", place: .account, status: .notConnected),
            .init(id: "saved_file", name: "file", place: .file, status: .connected),
            .init(id: "expired_file", name: "file", place: .file, status: .needsYou),
        ])
        let (withoutHealth, _) = make()
        backend.script(Backend.Endpoints.GetSources.self, [.success(list)])
        await withoutHealth.refresh()
        #expect(withoutHealth.sources.map(\.id) == ["google_calendar", "saved_file", "expired_file"])
        #expect(withoutHealth.source("expired_file")?.canConnect == false)
        await withoutHealth.connect("chatgpt")
        await withoutHealth.connect("healthkit")
        #expect(backend.sent.count == 1)
        let (withHealth, _) = make([Phone()])
        backend.script(Backend.Endpoints.GetSources.self, [.success(list)])
        await withHealth.refresh()
        #expect(withHealth.sources.map(\.id) == ["healthkit", "google_calendar", "saved_file", "expired_file"])
        #expect(withHealth.source("healthkit")?.canConnect == true)
    }

    @Test func missingIDInANonemptySharedListReloadsBeforeConnecting() async {
        let (data, connect) = make()
        let calendar = Backend.Sources.Source(id: "google_calendar", name: "calendar", place: .account, status: .connected)
        let docs = Backend.Sources.Source(id: "google_docs", name: "docs", place: .account, status: .notConnected)
        backend.script(Backend.Endpoints.GetSources.self, [.success(Listed(sources: [calendar]))])
        await connect.refresh()
        let list = Listed(sources: [calendar, docs])
        backend.script(Backend.Endpoints.GetSources.self, [.success(list), .success(list), .success(list)])
        await data.refresh()
        backend.script(Backend.Endpoints.ConnectSourceStart.self, [.failure(Backend.Failure(.upstreamUnavailable))])
        await data.connect("google_docs")
        #expect(backend.sent(Backend.Endpoints.ConnectSourceStart.self).map(\.id) == ["google_docs"])
        let seam: any Flows.SourcesData = data
        #expect(seam.lastFailure == .couldNotConnect)
        #expect(seam.notice == "couldn't connect. try again.")
    }

    @Test func expiredGoogleGrantReconnectsThroughTheSharedDoor() async {
        let (data, _) = make()
        let list = Listed(sources: [.init(
            id: "youtube", name: "youtube", place: .account, status: .needsYou, sharedGrant: "google"
        )])
        backend.script(Backend.Endpoints.GetSources.self, [.success(list), .success(list), .success(list)])
        await data.refresh()
        #expect(data.source("youtube")?.canConnect == true)
        backend.script(Backend.Endpoints.ConnectSourceStart.self, [.failure(Backend.Failure(.upstreamUnavailable))])
        await data.connect("youtube")
        #expect(backend.sent(Backend.Endpoints.ConnectSourceStart.self).map(\.id) == ["google_calendar"])
        #expect(data.notice == "couldn't connect. try again.")
    }

    @Test func emptyFailedReadsAndOfflineAreVisibleThroughTheNarrowSeam() async {
        let (data, _) = make()
        let seam: any Flows.SourcesData = data
        backend.script(Backend.Endpoints.GetSources.self, [.failure(Backend.Failure(.upstreamUnavailable))])
        await data.refresh()
        #expect(seam.notice == "can't reach retro right now. try again.")
        backend.script(Backend.Endpoints.GetSources.self, [.success(Listed(sources: []))])
        await data.refresh()
        #expect(seam.notice == nil)
        network.set(online: false)
        await data.refresh()
        #expect(seam.lastFailure == .offline)
        #expect(seam.notice == "you're offline. try again when you're back online.")
        network.set(online: true)
        backend.script(Backend.Endpoints.GetSources.self, [.success(Listed(sources: []))])
        await data.refresh()
        #expect(seam.notice == nil)
        data.stop()
        #expect(seam.notice == nil)
    }

    @Test func offlineConnectFailureSurvivesTheFollowingSuccessfulRead() async {
        let (data, _) = make()
        let list = Listed(sources: [.init(id: "google_calendar", name: "calendar", place: .account, status: .notConnected)])
        backend.script(Backend.Endpoints.GetSources.self, [.success(list), .success(list), .success(list)])
        await data.refresh()
        backend.script(Backend.Endpoints.ConnectSourceStart.self, [.failure(Backend.Failure(.offline))])
        await data.connect("google_calendar")
        #expect(data.lastFailure == .offline)
        #expect(data.notice == "you're offline. try again when you're back online.")
    }

    @Test func offlineKeepsListAndDoesNotConnect() async throws {
        try backend.script(Backend.Endpoints.GetSources.self, [.success(fixture())])
        let (data, _) = make()
        await data.refresh()
        let rows = data.sources
        network.set(online: false)
        await data.refresh()
        await data.connect("google_calendar")
        #expect(data.sources == rows)
        #expect(backend.sent.count == 1)
        #expect(data.lastFailure == .offline)
    }

    @Test func failedReadKeepsListAndStopRejectsLateRead() async throws {
        let (data, _) = make()
        try backend.script(Backend.Endpoints.GetSources.self, [.success(fixture()), .failure(Backend.Failure(.offline))])
        await data.refresh()
        let rows = data.sources
        await data.refresh()
        #expect(data.sources == rows)
        let gate = Gate()
        try backend.script(Backend.Endpoints.GetSources.self, [.success(fixture())])
        backend.hold(Backend.Endpoints.GetSources.self, behind: gate)
        let late = Task { await data.refresh() }
        while backend.sent.count < 3 {
            await Task.yield()
        }
        data.stop()
        gate.open()
        await late.value
        #expect(data.sources.isEmpty)
        let (other, _) = make()
        #expect(other.sources.isEmpty)
    }

    @Test func connectSharesOneSheetAndRereads() async throws {
        let (data, connect) = make()
        try backend.script(Backend.Endpoints.GetSources.self, [.success(fixture())])
        await data.refresh()
        let list = Listed(sources: [Backend.Sources.Source(
            id: "google_calendar", name: "calendar", place: .account, status: .syncing
        )])
        backend.script(Backend.Endpoints.GetSources.self, [.success(list), .success(list), .success(list)])
        backend.script(Backend.Endpoints.GetKnowsYou.self, [
            .success(.init(level: .little, connectedSources: 1, answers: 0)),
            .success(.init(level: .little, connectedSources: 1, answers: 0)),
        ])
        backend.script(Backend.Endpoints.ConnectSourceStart.self, [.success(.init(
            mode: .browser, authorizationUrl: URL(string: "https://accounts.google.com/auth")
        ))])
        signIn.holds = true
        signIn.results = [.finished(provider: "google_calendar", status: "syncing")]
        let first = Task { await data.connect("google_calendar") }
        while !signIn.waiting {
            await Task.yield()
        }
        var secondEntered = false
        let second = Task {
            secondEntered = true
            await data.connect("google_calendar")
        }
        var onboardingEntered = false
        let onboarding = Task {
            onboardingEntered = true
            return await connect.connect("google_calendar")
        }
        while !secondEntered || !onboardingEntered {
            await Task.yield()
        }
        signIn.release()
        await first.value
        await second.value
        _ = await onboarding.value
        #expect(signIn.opened.count == 1)
        #expect(backend.sent(Backend.Endpoints.ConnectSourceStart.self).count == 1)
        #expect(data.sources.first?.status == .syncing)
        #expect(backend.sent(Backend.Endpoints.GetSources.self).count == 4)
    }

    @Test func peopleKeepSeparateLists() async throws {
        let (first, _) = make()
        let (second, _) = make()
        try backend.script(Backend.Endpoints.GetSources.self, [.success(fixture()), .success(fixture("sources.minimal"))])
        await first.refresh()
        let firstRows = first.sources
        #expect(!firstRows.isEmpty && second.sources.isEmpty)
        await second.refresh()
        let secondRows = second.sources
        #expect(first.sources == firstRows && firstRows != secondRows)
        first.stop()
        #expect(first.sources.isEmpty && second.sources == secondRows)
    }

    private struct Tokens: Backend.TokenProviding {
        func accessToken() async throws -> String { "fixture-token" }
        func refreshAfterUnauthorized(failedToken _: String) async throws -> String { "fixture-token" }
    }

    @Test func realClientLogsOnlyTheDoorAndCounts() async throws {
        let session = URLSession.stubbed()
        let body = try Fixtures.data("06", "sources")
        StubProtocol.register(on: session) { request in (HTTPURLResponse.stub(request), body) }
        let log = Platform.Log.Recorder()
        let client = Backend.Client(
            configuration: .resolve(.local, info: [:], isRelease: false), session: session,
            tokens: Tokens(), reachability: network, clock: TestClock(), log: log
        )
        let connect = LiveConnectData(client: client, signIn: signIn, reachability: network)
        let data = LiveSourcesData(client: client, connect: connect, reachability: network)
        await data.refresh()
        #expect(!data.sources.isEmpty && log.events.count == 1)
        #expect(log.events.allSatisfy { event in
            if case .requestSent(path: .sources, status: 200, ms: _) = event {
                return true
            }
            return false
        })
        await data.sync("google_calendar")
        await data.disconnect("google_calendar")
        await data.deleteData(of: "google_calendar")
        #expect(StubProtocol.requests(on: session).count == 1 && log.events.count == 1)
    }
}
