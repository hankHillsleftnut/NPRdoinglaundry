import Foundation
import Observation
@testable import Retrospect
import Testing

/// CN.google: ON-6's live seam over a scripted backend, a scripted sign-in sheet and fixtures 06 and 01.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LiveConnectDataTests {
    typealias Listed = Backend.Endpoints.GetSources.Listed
    typealias Started = Backend.Sources.Started

    /// A sign-in sheet the test drives: it records each address and answers from a queue, optionally after a gate.
    @MainActor @Observable
    final class ScriptedSignIn: AccountSignIn {
        var results: [AccountSignInResult] = []
        private(set) var opened: [URL] = []
        private var gate: CheckedContinuation<Void, Never>?
        var holds = false
        private(set) var waiting = false

        func run(url: URL) async -> AccountSignInResult {
            opened.append(url)
            if holds {
                waiting = true
                await withCheckedContinuation { gate = $0 }
            }
            return results.isEmpty ? .failed : results.removeFirst()
        }

        func release() {
            gate?.resume()
            gate = nil
        }
    }

    private struct Phone: OnDeviceConnector {
        let sourceID = "healthkit"
        let result: OnDeviceResult
        func connect() async -> OnDeviceResult { result }
    }

    private let backend = ScriptedBackend()
    private let signIn = ScriptedSignIn()
    private let network = ManualReachability()
    /// How much time has passed on the hold's clock.
    private let passed = Platform.Box(Duration.zero)
    private let authorize = URL(string: "https://accounts.google.com/o/oauth2/v2/auth?state=invented")!

    private func fixture(_ name: String) throws -> Listed {
        try JSONDecoder.contract.decode(Backend.Envelope<Listed>.self, from: Fixtures.data("06", name)).data
    }

    private func meter(_ name: String) throws -> Backend.Sources.KnowsYouRead {
        try JSONDecoder.contract.decode(Backend.Envelope<Backend.Sources.KnowsYouRead>.self, from: Fixtures.data("01", name)).data
    }

    private func make(_ connectors: [any OnDeviceConnector] = []) -> LiveConnectData {
        // no wait between the looks at a settling grant (F336); the hold's clock is the test's
        let passed = passed
        let start = ContinuousClock.now
        return LiveConnectData(
            client: backend, signIn: signIn, reachability: network, deviceConnectors: connectors, settle: {},
            instant: { start + passed.value }
        )
    }

    /// The fixture list with `google_docs` (a `notConnected` offered row) as `status`.
    private func fixture(docs status: Backend.Sources.Status) throws -> Listed {
        try Listed(sources: fixture("sources").sources.map { source in
            source.id == "google_docs"
                ? Backend.Sources.Source(id: source.id, name: source.name, place: source.place, status: status, purpose: source.purpose)
                : source
        })
    }

    private func state(_ data: LiveConnectData, _ id: String) -> Flows.ConnectSource.State? {
        data.sources.first { $0.id == id }?.state
    }

    private func loaded(_ list: Listed? = nil, devices: [any OnDeviceConnector] = []) async throws -> LiveConnectData {
        try backend.script(Backend.Endpoints.GetSources.self, [.success(list ?? fixture("sources"))])
        try backend.script(Backend.Endpoints.GetKnowsYou.self, [.success(meter("knows-you.better"))])
        let data = make(devices)
        await data.refresh()
        return data
    }

    // MARK: Reading

    @Test("refresh maps the fixture: account rows only, comingSoon and unknown hidden, no on-phone row without a connector")
    func refreshMapsTheFixture() async throws {
        let data = try await loaded()
        #expect(data.sources.map(\.id) == ["google_calendar", "youtube", "google_docs"])
        #expect(state(data, "google_calendar") == .connected && state(data, "youtube") == .problem && state(data, "google_docs") == .available)
        #expect(data.sources.allSatisfy { $0.group == .yourOtherApps && $0.kind == .account })
        #expect(data.sources.first?.name == "calendar")
    }

    @Test("an on-phone row appears only when a connector is registered for it")
    func onPhoneRowNeedsAConnector() async throws {
        let data = try await loaded(devices: [Phone(result: .connected)])
        let health = try #require(data.sources.first { $0.id == "healthkit" })
        #expect(health.group == .onThisIphone && health.kind == .onDevice && health.state == .connected)
        #expect(data.sources.contains { $0.id == "screen_time" } == false)
    }

    @Test("the meter follows the server's level")
    func theMeterFollowsTheLevel() async throws {
        for (name, filled) in [("knows-you.little", 1), ("knows-you.better", 4), ("knows-you.well", 6)] {
            try backend.script(Backend.Endpoints.GetSources.self, [.success(fixture("sources"))])
            try backend.script(Backend.Endpoints.GetKnowsYou.self, [.success(meter(name))])
            let data = make()
            await data.refresh()
            #expect(data.knowsYou.filled == filled && data.knowsYou.steps == 6, "\(name)")
        }
    }

    @Test("refreshed says whether the read landed: a failed read is false and never passes an empty or old list off as the answer")
    func refreshedReportsAFailedRead() async throws {
        backend.script(Backend.Endpoints.GetSources.self, [.failure(Backend.Failure(.offline))])
        let fresh = make()
        #expect(await fresh.refreshed() == false)
        #expect(fresh.sources.isEmpty)

        try backend.script(Backend.Endpoints.GetSources.self, [.success(fixture("sources"))])
        try backend.script(Backend.Endpoints.GetKnowsYou.self, [.success(meter("knows-you.better"))])
        #expect(await fresh.refreshed())
        #expect(state(fresh, "google_calendar") == .connected)

        backend.script(Backend.Endpoints.GetSources.self, [.failure(Backend.Failure(.offline))])
        #expect(await fresh.refreshed() == false)
        #expect(state(fresh, "google_calendar") == .connected, "the last list stays")
    }

    // MARK: Connecting an account

    @Test("connect runs the sheet once with the door's address, re-reads, and is connected when the list now says so")
    func connectGoogleDocs() async throws {
        let data = try await loaded()
        backend.script(Backend.Endpoints.ConnectSourceStart.self, [.success(Started(mode: .browser, authorizationUrl: authorize))])
        try backend.script(Backend.Endpoints.GetSources.self, [.success(fixture(docs: .syncing))])
        try backend.script(Backend.Endpoints.GetKnowsYou.self, [.success(meter("knows-you.well"))])
        signIn.results = [.finished(provider: "google_docs", status: "syncing")]
        let outcome = await data.connect("google_docs")
        #expect(outcome == .connected)
        #expect(signIn.opened == [authorize])
        #expect(state(data, "google_docs") == .connected && data.lastFailure == nil)
        #expect(backend.sent(Backend.Endpoints.ConnectSourceStart.self).map(\.id) == ["google_docs"])
        #expect(backend.sent(Backend.Endpoints.GetSources.self).count == 2)
        #expect(data.knowsYou.filled == 6)
    }

    @Test("a cancelled sheet is not connected, leaves the row as it was, and records no failure")
    func cancelledLeavesTheRow() async throws {
        let data = try await loaded()
        backend.script(Backend.Endpoints.ConnectSourceStart.self, [.success(Started(mode: .browser, authorizationUrl: authorize))])
        signIn.results = [.cancelled]
        #expect(await data.connect("google_docs") == .notConnected)
        #expect(state(data, "google_docs") == .available && data.lastFailure == nil)
    }

    @Test("an error return, a failed sheet, a 404 and an upstream failure are each not connected with a failure set")
    func failuresSetLastFailure() async throws {
        let data = try await loaded()
        let start = Backend.Endpoints.ConnectSourceStart.self
        // error status
        backend.script(start, [.success(Started(mode: .browser, authorizationUrl: authorize))])
        signIn.results = [.finished(provider: "google_docs", status: "error")]
        #expect(await data.connect("google_docs") == .notConnected && data.lastFailure == .couldNotConnect)
        // failed sheet
        backend.script(start, [.success(Started(mode: .browser, authorizationUrl: authorize))])
        signIn.results = [.failed]
        #expect(await data.connect("google_docs") == .notConnected && data.lastFailure == .couldNotConnect)
        // 404, then upstream_unavailable
        for kind in [Backend.Failure.Kind.notFound, .upstreamUnavailable] {
            backend.script(start, [.failure(Backend.Failure(kind))])
            #expect(await data.connect("google_docs") == .notConnected && data.lastFailure == .couldNotConnect)
        }
        #expect(state(data, "google_docs") == .available)
    }

    @Test("an address that is not https, carries sign-in details, or is not a browser answer is never opened")
    func unsafeAddressesAreNotOpened() async throws {
        let data = try await loaded()
        let bad = [
            "http://accounts.google.com/auth",
            "retrospect://integration-connected?provider=x&status=syncing",
            "https://accounts.google.com@evil.example/auth",
            "https://127.0.0.1/auth",
            "javascript:alert(1)",
        ]
        for text in bad {
            backend.script(Backend.Endpoints.ConnectSourceStart.self, [.success(Started(mode: .browser, authorizationUrl: URL(string: text)))])
            #expect(await data.connect("google_docs") == .notConnected, "\(text)")
        }
        backend.script(Backend.Endpoints.ConnectSourceStart.self, [.success(Started(mode: .onPhone, authorizationUrl: authorize))])
        #expect(await data.connect("google_docs") == .notConnected)
        #expect(signIn.opened.isEmpty)
        #expect(LiveConnectData.canOpen(authorize))
    }

    @Test("a second tap while the sheet is open runs one session and gets the first's outcome")
    func doubleTapRunsOneSession() async throws {
        let data = try await loaded()
        backend.script(Backend.Endpoints.ConnectSourceStart.self, [.success(Started(mode: .browser, authorizationUrl: authorize))])
        try backend.script(Backend.Endpoints.GetSources.self, [.success(fixture(docs: .connected))])
        try backend.script(Backend.Endpoints.GetKnowsYou.self, [.success(meter("knows-you.better"))])
        signIn.holds = true
        signIn.results = [.finished(provider: "google_docs", status: "syncing")]
        let first = Task { await data.connect("google_docs") }
        await observedUntil { data.sources.first { $0.id == "google_docs" }?.state == .connecting && signIn.waiting }
        let second = Task { await data.connect("google_docs") }
        await Task.yield()
        signIn.release()
        #expect(await first.value == .connected)
        #expect(await second.value == .connected)
        #expect(signIn.opened.count == 1)
        #expect(backend.sent(Backend.Endpoints.ConnectSourceStart.self).count == 1)
    }

    @Test("offline: no sheet and no door call, the failure is offline, and the last list stays")
    func offlineOpensNothing() async throws {
        let data = try await loaded()
        network.set(online: false)
        #expect(await data.connect("google_docs") == .notConnected)
        #expect(data.lastFailure == .offline && signIn.opened.isEmpty)
        #expect(backend.sent(Backend.Endpoints.ConnectSourceStart.self).isEmpty)
        #expect(data.sources.count == 3)
    }

    @Test("after stop() a sheet that returns late changes nothing, and the shown list is gone")
    func stopDropsALateSheet() async throws {
        let data = try await loaded()
        backend.script(Backend.Endpoints.ConnectSourceStart.self, [.success(Started(mode: .browser, authorizationUrl: authorize))])
        signIn.holds = true
        signIn.results = [.finished(provider: "google_docs", status: "syncing")]
        let pending = Task { await data.connect("google_docs") }
        await observedUntil { signIn.waiting }
        data.stop()
        signIn.release()
        #expect(await pending.value == .notConnected)
        #expect(data.sources.isEmpty && data.lastFailure == nil)
        #expect(backend.sent(Backend.Endpoints.GetSources.self).count == 1, "no re-read after stop")
        await data.refresh()
        #expect(data.sources.isEmpty)
        #expect(await data.connect("google_docs") == .notConnected)
    }

    @Test("two people on one phone never see each other's list")
    func twoPeopleDoNotShare() async throws {
        let first = try await loaded()
        let second = make()
        #expect(first.sources.count == 3 && second.sources.isEmpty)
        first.stop()
        #expect(first.sources.isEmpty)
        backend.script(Backend.Endpoints.GetSources.self, [.success(Listed(sources: []))])
        try backend.script(Backend.Endpoints.GetKnowsYou.self, [.success(meter("knows-you.little"))])
        await second.refresh()
        #expect(second.sources.isEmpty && second.knowsYou.level == .little)
    }

    @Test("different Google rows share one consent and one door request")
    func differentRowsShareOneSession() async throws {
        let data = try await loaded()
        backend.script(Backend.Endpoints.ConnectSourceStart.self, [.success(Started(mode: .browser, authorizationUrl: authorize))])
        try backend.script(Backend.Endpoints.GetSources.self, [.success(fixture(docs: .connected))])
        signIn.holds = true
        signIn.results = [.finished(provider: "google_docs", status: "syncing")]
        let first = Task { await data.connect("google_docs") }
        await observedUntil { signIn.waiting }
        #expect(await data.connect("youtube") == .notConnected)
        #expect(backend.sent(Backend.Endpoints.ConnectSourceStart.self).count == 1)
        #expect(signIn.opened.count == 1)
        signIn.release()
        #expect(await first.value == .connected)
    }

    @Test("a shared Google needs-you row uses an offered sibling door")
    func sharedGoogleUsesOfferedDoor() async throws {
        let data = try await loaded()
        backend.script(Backend.Endpoints.ConnectSourceStart.self, [.success(Started(mode: .browser, authorizationUrl: authorize))])
        signIn.results = [.cancelled]
        #expect(await data.connect("youtube") == .notConnected)
        #expect(backend.sent(Backend.Endpoints.ConnectSourceStart.self).map(\.id) == ["google_calendar"])
        #expect(data.lastFailure == nil)
    }

    @Test("an offered Gmail row asks for its own door, not the calendar sibling")
    func gmailUsesItsOwnDoor() async throws {
        let list = Listed(sources: [Backend.Sources.Source(id: "gmail", name: "email", place: .account, status: .notConnected)])
        let data = try await loaded(list)
        #expect(data.sources.map(\.id) == ["gmail"])
        backend.script(Backend.Endpoints.ConnectSourceStart.self, [.success(Started(mode: .browser, authorizationUrl: authorize))])
        signIn.results = [.cancelled]
        #expect(await data.connect("gmail") == .notConnected)
        #expect(backend.sent(Backend.Endpoints.ConnectSourceStart.self).map(\.id) == ["gmail"])
    }

    @Test("account rows without a known offered door are hidden and cannot start a request")
    func unsupportedAccountHasNoTap() async throws {
        let list = Listed(sources: [Backend.Sources.Source(id: "unsupported", name: "account", place: .account, status: .needsYou)])
        let data = try await loaded(list)
        #expect(data.sources.isEmpty)
        #expect(await data.connect("unsupported") == .notConnected)
        #expect(backend.sent(Backend.Endpoints.ConnectSourceStart.self).isEmpty)
    }

    @Test("a failed source re-read after consent shows a retry failure")
    func finishedReadFailureIsVisible() async throws {
        let data = try await loaded()
        backend.script(Backend.Endpoints.ConnectSourceStart.self, [.success(Started(mode: .browser, authorizationUrl: authorize))])
        backend.script(Backend.Endpoints.GetSources.self, [.failure(Backend.Failure(.offline))])
        signIn.results = [.finished(provider: "google_docs", status: "syncing")]
        #expect(await data.connect("google_docs") == .notConnected)
        #expect(data.lastFailure == .couldNotConnect)
        #expect(state(data, "google_docs") == .available)
    }

    private func waitForGate(_ gate: Gate) async throws {
        for _ in 0 ..< 10000 {
            if gate.waiting > 0 {
                return
            }
            try Task.checkCancellation()
            await Task.yield()
        }
        throw CancellationError()
    }

    @Test("stop during a direct source read prevents the meter request")
    func stopDuringSourceRead() async throws {
        let gate = Gate()
        defer { gate.open() }
        try backend.script(Backend.Endpoints.GetSources.self, [.success(fixture("sources"))])
        backend.hold(Backend.Endpoints.GetSources.self, behind: gate)
        let data = make()
        let read = Task { await data.refresh() }
        try await waitForGate(gate)
        data.stop()
        gate.open()
        await read.value
        #expect(backend.sent(Backend.Endpoints.GetKnowsYou.self).isEmpty)
        #expect(data.sources.isEmpty && data.lastFailure == nil)
    }

    @Test("stop during a door request cannot restore an error after cancellation")
    func stopDuringDoorRequest() async throws {
        let data = try await loaded()
        let gate = Gate()
        defer { gate.open() }
        backend.script(Backend.Endpoints.ConnectSourceStart.self, [.failure(Backend.Failure(.offline))])
        backend.hold(Backend.Endpoints.ConnectSourceStart.self, behind: gate)
        let pending = Task { await data.connect("google_docs") }
        try await waitForGate(gate)
        data.stop()
        #expect(await pending.value == .notConnected)
        #expect(data.lastFailure == nil && data.sources.isEmpty)
        #expect(signIn.opened.isEmpty)
    }

    @MainActor @Observable
    final class HeldNetwork: Backend.Reachability {
        var waiting = false
        private var pending: CheckedContinuation<Bool, Never>?
        var isOnline: Bool {
            get async {
                waiting = true
                return await withCheckedContinuation { pending = $0 }
            }
        }

        nonisolated func changes() -> AsyncStream<Bool> { AsyncStream { $0.finish() } }

        func release(online: Bool) {
            pending?.resume(returning: online)
            pending = nil
        }
    }

    @Test("stop during reachability neither sends a door request nor records offline", arguments: [true, false])
    func stopDuringReachability(online: Bool) async throws {
        let network = HeldNetwork()
        let data = LiveConnectData(client: backend, signIn: signIn, reachability: network)
        try backend.script(Backend.Endpoints.GetSources.self, [.success(fixture("sources"))])
        await data.refresh()
        let pending = Task { await data.connect("google_docs") }
        await observedUntil { network.waiting }
        data.stop()
        network.release(online: online)
        #expect(await pending.value == .notConnected)
        #expect(backend.sent(Backend.Endpoints.ConnectSourceStart.self).isEmpty)
        #expect(data.lastFailure == nil && data.sources.isEmpty)
    }

    // MARK: Connecting on the phone

    @Test("an on-phone connect calls its connector; denied and unavailable are not connected with no failure; connected re-reads")
    func onPhoneOutcomes() async throws {
        for (result, expected, failure) in [
            (OnDeviceResult.denied, Flows.ConnectOutcome.notConnected, nil), (.unavailable, .notConnected, nil),
            (.failed, .notConnected, Flows.ConnectFailure.couldNotConnect),
        ] {
            let list = Listed(sources: [Backend.Sources.Source(id: "healthkit", name: "health", place: .onPhone, status: .notConnected)])
            let data = try await loaded(list, devices: [Phone(result: result)])
            #expect(await data.connect("healthkit") == expected)
            #expect(data.lastFailure == failure && state(data, "healthkit") == .available)
        }
        let list = Listed(sources: [Backend.Sources.Source(id: "healthkit", name: "health", place: .onPhone, status: .notConnected)])
        let data = try await loaded(list, devices: [Phone(result: .connected)])
        backend.script(
            Backend.Endpoints.GetSources.self,
            [.success(Listed(sources: [Backend.Sources.Source(id: "healthkit", name: "health", place: .onPhone, status: .syncing)]))]
        )
        try backend.script(Backend.Endpoints.GetKnowsYou.self, [.success(meter("knows-you.better"))])
        #expect(await data.connect("healthkit") == .connected)
        #expect(state(data, "healthkit") == .connected)
    }

    // MARK: The sheet's callback

    @Test("the system sheet accepts only the integration-connected return with short names")
    func callbackParsing() throws {
        let ok = try #require(URL(string: "retrospect://integration-connected?provider=google_docs&status=syncing"))
        #expect(SystemAccountSignIn.parse(ok) == .finished(provider: "google_docs", status: "syncing"))
        for text in [
            "retrospect://other?provider=a&status=syncing",
            "https://integration-connected/?provider=a&status=syncing",
            "retrospect://integration-connected?provider=A%20B&status=syncing",
            "retrospect://integration-connected?provider=a",
        ] {
            #expect(try SystemAccountSignIn.parse(#require(URL(string: text))) == .failed, "\(text)")
        }
        #expect(SystemAccountSignIn.result(callback: nil, error: nil) == .failed)
        #expect(SystemAccountSignIn.result(callback: nil, error: CancellationError()) == .failed)
    }

    // MARK: F336 (B21): the rows after the sheet returns

    @Test("F336: a grant the server took reads 'needs you' until its first read starts; the row lands connected on a later look, with no failure")
    func aTakenGrantSettles() async throws {
        let data = try await loaded()
        backend.script(Backend.Endpoints.ConnectSourceStart.self, [.success(Started(mode: .browser, authorizationUrl: authorize))])
        // his phone, 16 Nov: the consent landed and the rows still said "connect"; they turned connected a little later
        try backend.script(Backend.Endpoints.GetSources.self, [
            .success(fixture(docs: .needsYou)), .success(fixture(docs: .needsYou)), .success(fixture(docs: .connected)),
        ])
        signIn.results = [.finished(provider: "google_docs", status: "syncing")]
        let outcome = await data.connect("google_docs")
        #expect(outcome == .connected)
        #expect(state(data, "google_docs") == .connected && data.lastFailure == nil)
        #expect(backend.sent(Backend.Endpoints.GetSources.self).count == 4, "the first read, the read on return, two more looks")
        #expect(signIn.opened.count == 1, "one consent: never asked to connect Google again")
    }

    @Test("F336: a grant that has not landed when the looks run out is 'still connecting', never 'that didn't connect'; the row is as the server last said")
    func aGrantStillSettlingIsNotAFailure() async throws {
        let data = try await loaded()
        backend.script(Backend.Endpoints.ConnectSourceStart.self, [.success(Started(mode: .browser, authorizationUrl: authorize))])
        try backend.script(Backend.Endpoints.GetSources.self, Array(repeating: .success(fixture(docs: .needsYou)), count: LiveConnectData.settleLooks + 1))
        signIn.results = [.finished(provider: "google_docs", status: "syncing")]
        let outcome = await data.connect("google_docs")
        #expect(outcome == .notConnected)
        #expect(data.lastFailure == .stillConnecting)
        #expect(backend.sent(Backend.Endpoints.GetSources.self).count == LiveConnectData.settleLooks + 2)
        // PR #413 review: the row stays "connecting" after the window, so there is no connect pill to press a second time
        #expect(state(data, "google_docs") == .connecting)
        try backend.script(Backend.Endpoints.GetSources.self, [.success(fixture(docs: .needsYou)), .success(fixture(docs: .needsYou))])
        await data.refresh()
        #expect(state(data, "google_docs") == .connecting, "a later look that still reads needs-you keeps it held")
        // once the hold has run out the server's word is believed: needs you, so connect is offered again
        passed.value = LiveConnectData.settleHold
        await data.refresh()
        #expect(state(data, "google_docs") == .problem)
    }

    @Test("PR #413 review: a held row is let go at once when the server says it is not connected, and lands when it says connected")
    func aHeldRowFollowsTheServer() async throws {
        for (status, shown) in [(Backend.Sources.Status.notConnected, Flows.ConnectSource.State.available), (.syncing, .connected)] {
            let data = try await loaded()
            backend.script(Backend.Endpoints.ConnectSourceStart.self, [.success(Started(mode: .browser, authorizationUrl: authorize))])
            var lists = try [Result<Listed, Backend.Failure>](repeating: .success(fixture(docs: .needsYou)), count: LiveConnectData.settleLooks + 1)
            try lists.append(.success(fixture(docs: status)))
            backend.script(Backend.Endpoints.GetSources.self, lists)
            signIn.results = [.finished(provider: "google_docs", status: "syncing")]
            _ = await data.connect("google_docs")
            #expect(state(data, "google_docs") == .connecting)
            await data.refresh()
            #expect(state(data, "google_docs") == shown)
        }
    }

    @Test("F336: an error return or a failed sheet still reads the list again, so rows that did land show connected")
    func aFailedReturnStillReadsTheList() async throws {
        // the callback said error (one member of the grant failed) while this row's connection landed
        var data = try await loaded()
        backend.script(Backend.Endpoints.ConnectSourceStart.self, [.success(Started(mode: .browser, authorizationUrl: authorize))])
        try backend.script(Backend.Endpoints.GetSources.self, [.success(fixture(docs: .connected))])
        signIn.results = [.finished(provider: "google_docs", status: "error")]
        #expect(await data.connect("google_docs") == .connected)
        #expect(state(data, "google_docs") == .connected && data.lastFailure == nil)

        // nothing landed: the failure, as before, after one look
        data = try await loaded()
        backend.script(Backend.Endpoints.ConnectSourceStart.self, [.success(Started(mode: .browser, authorizationUrl: authorize))])
        try backend.script(Backend.Endpoints.GetSources.self, [.success(fixture("sources"))])
        signIn.results = [.failed]
        #expect(await data.connect("google_docs") == .notConnected)
        #expect(state(data, "google_docs") == .available && data.lastFailure == .couldNotConnect)
    }
}
