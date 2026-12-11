//
//  LiveConnectData.swift
//  CN.google: ON-6's live seam, built per signed-in person. The sources and the knows-you meter come from the
//  server (`GET /v2/sources`, `GET /v2/knows-you`); an account source connects through the system sign-in sheet
//  (`POST /v2/sources/:id/connect`), an on-phone one through a registered `OnDeviceConnector`. After `stop()`
//  nothing is read or changed, a sheet that returns late changes nothing, and the shown list is erased.
//  F336 (B21): whatever the sheet returns, the list is read again, so the rows always say what the server says; a
//  grant the server took still shows "needs you" until its first read starts, so the rows of that grant show
//  "connecting" while the list is looked at a few more times (`settle` between looks), then land.
//  Not logged: provider ids, addresses, state, error text. The page is wired by CN.live, not here.
//
import Foundation
import Observation

/// What an on-phone connect did. Carries nothing the person read or wrote.
enum OnDeviceResult: Hashable, Sendable {
    case connected
    /// The person said no in iOS's own sheet.
    case denied
    /// This device cannot (no Health on this iPad).
    case unavailable
    case failed
}

/// One on-phone source's connect: asks iOS, tells the server, queues what it reads. CN.health registers `healthkit`.
protocol OnDeviceConnector: Sendable {
    var sourceID: String { get }
    func connect() async -> OnDeviceResult
}

@MainActor
@Observable
final class LiveConnectData: Flows.Connect {
    /// The meter's steps (Paper `c:knows-you-meter`).
    static let meterSteps = 6

    private(set) var sources: [Flows.ConnectSource] = []
    private(set) var knowsYou = Flows.KnowsYou(filled: 1, steps: LiveConnectData.meterSteps, level: .little)
    private(set) var lastFailure: Flows.ConnectFailure?

    @ObservationIgnored private let client: any Backend.Sending
    @ObservationIgnored private let signIn: any AccountSignIn
    @ObservationIgnored private let reachability: any Backend.Reachability
    @ObservationIgnored private let connectors: [String: any OnDeviceConnector]
    @ObservationIgnored private var stopped = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var accountDoors: [String: String] = [:]
    @ObservationIgnored private var runningAccount: String?
    /// One attempt per source at a time: a second tap gets the first's outcome.
    @ObservationIgnored private var running: [String: Task<Flows.ConnectOutcome, Never>] = [:]
    /// F336: the server's last list as it came, so the rows can be drawn again once a grant has settled.
    @ObservationIgnored private var listed: [Backend.Sources.Source] = []
    /// F336: rows whose grant the server took and whose first read has not started: shown `connecting`, never the pill.
    @ObservationIgnored private var settling: Set<String> = []
    /// F336: the wait between two looks at the list while a grant settles (tests pass none).
    @ObservationIgnored private let settle: @Sendable () async -> Void

    /// When a taken grant's rows stop being held as `connecting` whatever the server says (review, PR #413).
    @ObservationIgnored private var settlingUntil: ContinuousClock.Instant?
    @ObservationIgnored private let instant: @Sendable () -> ContinuousClock.Instant
    /// How long a taken grant's rows are held as `connecting` (no connect pill, so no second sign-in) while the
    /// server still reads "needs you": a fresh grant reads that until its first read starts. After this the server's
    /// word is believed again. A row lands (connected) or is let go (not connected) sooner, as soon as the server says so.
    nonisolated static let settleHold: Duration = .seconds(100)

    /// F336: how many more times the list is read while a taken grant settles (about 20 seconds in all).
    nonisolated static let settleLooks = 10
    /// F336: the wait between those looks.
    nonisolated static let settleWait: Duration = .seconds(2)

    init(
        client: any Backend.Sending, signIn: any AccountSignIn, reachability: any Backend.Reachability,
        deviceConnectors: [any OnDeviceConnector] = [],
        settle: @escaping @Sendable () async -> Void = { try? await ContinuousClock().sleep(for: LiveConnectData.settleWait) },
        instant: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        self.instant = instant
        self.client = client
        self.signIn = signIn
        self.reachability = reachability
        self.settle = settle
        connectors = Dictionary(deviceConnectors.map { ($0.sourceID, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The person signed out: the list and meter are erased and nothing more is read or changed.
    func stop() {
        stopped = true
        generation += 1
        sources = []
        listed = []
        settling = []
        settlingUntil = nil
        accountDoors = [:]
        knowsYou = Flows.KnowsYou(filled: 1, steps: Self.meterSteps, level: .little)
        lastFailure = nil
        for task in running.values {
            task.cancel()
        }
        running = [:]
        runningAccount = nil
    }

    // MARK: Reading

    func refresh() async {
        _ = await readSources()
    }

    /// `refresh()` that says whether the read landed: false (offline, a failed or superseded read, stopped) leaves
    /// `sources` as it was, so an empty or old list is never taken for the server's answer.
    func refreshed() async -> Bool {
        await readSources()
    }

    /// Reports a failed or superseded source read so a completed consent never resets silently.
    private func readSources() async -> Bool {
        guard !stopped, !Task.isCancelled else { return false }
        generation += 1
        let mine = generation
        guard let listed = try? await client.send(Backend.Endpoints.GetSources()), !stopped, !Task.isCancelled, mine == generation else { return false }
        let meter = try? await client.send(Backend.Endpoints.GetKnowsYou())
        // Only the newest look is shown, and never after stop().
        guard !stopped, !Task.isCancelled, mine == generation else { return false }
        self.listed = listed.sources
        draw()
        accountDoors = Dictionary(listed.sources.compactMap { source in
            guard source.place == .account, let door = Self.accountDoor(for: source) else { return nil }
            return (source.id, door)
        }, uniquingKeysWith: { first, _ in first })
        if let meter {
            knowsYou = Self.knowsYou(from: meter)
        }
        return true
    }

    /// The server's last list as the page shows it; a row whose grant is settling shows `connecting` until it lands.
    private func draw() {
        let mapped = Self.map(listed, connectors: Set(connectors.keys))
        // a held row is let go when it lands, when the server says it is not connected at all, or when the hold runs out
        if let until = settlingUntil, instant() >= until {
            settling = []
        }
        settling.subtract(mapped.filter { $0.state == .connected || $0.state == .available }.map(\.id))
        if settling.isEmpty {
            settlingUntil = nil
        }
        sources = mapped.map { source in
            var source = source
            if settling.contains(source.id), source.state != .connected {
                source.state = .connecting
            }
            return source
        }
    }

    // MARK: Connecting

    /// Uses the same door and connector rules as the shared list, even before that list has loaded.
    func canConnect(_ source: Backend.Sources.Source) -> Bool {
        !stopped && !Self.map([source], connectors: Set(connectors.keys)).isEmpty
    }

    func connect(_ id: Flows.ConnectSource.ID) async -> Flows.ConnectOutcome {
        guard !stopped else { return .notConnected }
        if let existing = running[id] {
            return await existing.value
        }
        // Account sources share the system sheet, and Google's rows share one grant.
        if sources.first(where: { $0.id == id })?.kind == .account {
            guard runningAccount == nil else { return .notConnected }
            runningAccount = id
        }
        let task = Task { await attempt(id) }
        running[id] = task
        let outcome = await task.value
        if !stopped {
            running[id] = nil
            if runningAccount == id {
                runningAccount = nil
            }
        }
        return outcome
    }

    private func attempt(_ id: String) async -> Flows.ConnectOutcome {
        guard !stopped, !Task.isCancelled else { return .notConnected }
        lastFailure = nil
        guard let source = sources.first(where: { $0.id == id }) else { return .notConnected }
        switch source.kind {
        case .onDevice: return await connectOnPhone(source)
        case .account: return await connectAccount(source)
        case .unknown: return .notConnected
        }
    }

    private func connectOnPhone(_ source: Flows.ConnectSource) async -> Flows.ConnectOutcome {
        guard let connector = connectors[source.id] else { return .notConnected }
        mark(source.id, as: .connecting)
        let result = await connector.connect()
        guard !stopped else { return .notConnected }
        switch result {
        case .connected:
            await refresh()
            return finish(source)
        case .denied, .unavailable:
            restore(source)
            return .notConnected
        case .failed:
            restore(source)
            lastFailure = .couldNotConnect
            return .notConnected
        }
    }

    private func connectAccount(_ source: Flows.ConnectSource) async -> Flows.ConnectOutcome {
        guard let door = accountDoors[source.id] else { return .notConnected }
        let online = await reachability.isOnline
        guard !stopped, !Task.isCancelled else { return .notConnected }
        guard online else {
            lastFailure = .offline
            return .notConnected
        }
        mark(source.id, as: .connecting)
        let started: Backend.Sources.Started
        do {
            started = try await client.send(Backend.Endpoints.ConnectSourceStart(id: door))
        } catch {
            return failed(source, offline: (error as? Backend.Failure)?.kind == .offline)
        }
        guard !stopped else { return .notConnected }
        guard started.mode == .browser, let url = started.authorizationUrl, Self.canOpen(url) else {
            return failed(source)
        }
        let result = await signIn.run(url: url)
        guard !stopped else { return .notConnected }
        return await finishSignIn(result, source: source)
    }

    private func finishSignIn(_ result: AccountSignInResult, source: Flows.ConnectSource) async -> Flows.ConnectOutcome {
        switch result {
        case .cancelled:
            restore(source)
            return .notConnected
        case .failed:
            return await failedAfterLooking(source)
        case let .finished(_, status):
            guard status == "syncing" else { return await failedAfterLooking(source) }
            let read = await readSources()
            guard !stopped else { return .notConnected }
            guard read else { return failed(source) }
            await settleGrant(of: source)
            guard !stopped else { return .notConnected }
            return finish(source)
        }
    }

    /// F336 (B21): the sheet or the callback said it failed, but the grant fans out to several rows and some may have
    /// landed (his Gmail failed while docs, calendar and YouTube connected): one look, so the rows never stay stale.
    /// Connected only when the list now says so; otherwise the failure, as before.
    private func failedAfterLooking(_ source: Flows.ConnectSource) async -> Flows.ConnectOutcome {
        let read = await readSources()
        guard !stopped, !Task.isCancelled else { return .notConnected }
        if read, sources.first(where: { $0.id == source.id })?.state == .connected {
            return .connected
        }
        return failed(source)
    }

    /// F336: the server took the grant; its rows read "needs you" until their first read starts. They show
    /// `connecting` while the list is read a few more times, and the wait ends as soon as the tapped row lands (or is
    /// let go), a read fails, or the looks run out. Rows still held stay `connecting` (see `settleHold`).
    private func settleGrant(of source: Flows.ConnectSource) async {
        let grant = listed.first { $0.id == source.id }?.sharedGrant
        let rows = grant == nil ? [source.id] : listed.filter { $0.sharedGrant == grant }.map(\.id)
        guard sources.first(where: { $0.id == source.id })?.state != .connected else { return }
        // held from now: the rows show `connecting` (no pill to press again) until they land, the server says they
        // are not connected, or the hold runs out. The page keeps looking after this window (`ConnectModel.keepLooking`).
        settling = Set(rows)
        settlingUntil = instant() + Self.settleHold
        draw()
        var looks = 0
        while !stopped, !Task.isCancelled, looks < Self.settleLooks, settling.contains(source.id) {
            await settle()
            guard !stopped, !Task.isCancelled, await readSources() else { break }
            looks += 1
        }
        guard !stopped else { return }
        if settling.contains(source.id) {
            // the grant was taken; the row has not landed in the looks there were. Calm words, never "that didn't connect"
            lastFailure = .stillConnecting
        }
    }

    /// `.connected` when the re-read list now shows the source connected; otherwise the row goes back as it was.
    private func finish(_ source: Flows.ConnectSource) -> Flows.ConnectOutcome {
        guard !stopped else { return .notConnected }
        if sources.first(where: { $0.id == source.id })?.state == .connected {
            return .connected
        }
        // a row held while its grant settles stays `connecting` (no connect pill): it is not put back to its old state
        if !settling.contains(source.id) {
            restore(source)
        }
        return .notConnected
    }

    private func failed(_ source: Flows.ConnectSource, offline: Bool = false) -> Flows.ConnectOutcome {
        guard !stopped, !Task.isCancelled else { return .notConnected }
        restore(source)
        lastFailure = offline ? .offline : .couldNotConnect
        return .notConnected
    }

    private func mark(_ id: String, as state: Flows.ConnectSource.State) {
        guard let index = sources.firstIndex(where: { $0.id == id }) else { return }
        sources[index].state = state
    }

    /// Puts the row back to the state it had when the tap came, unless a re-read has already changed it.
    private func restore(_ source: Flows.ConnectSource) {
        guard let index = sources.firstIndex(where: { $0.id == source.id }), sources[index].state == .connecting else { return }
        sources[index].state = source.state
    }

    // MARK: Pure parts

    /// An address the sheet may open: `https`, a host, no sign-in details in it, and not a bare IP address.
    static func canOpen(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host(percentEncoded: false)?.lowercased(), host.contains("."),
              url.user == nil, url.password == nil,
              !host.allSatisfy({ $0.isNumber || $0 == "." }), !host.contains(":") else { return false }
        return true
    }

    /// The meter: 1 step for `little`, 3 for `better`, 5 for `well`, plus 1 more when a source is connected and the
    /// meter is not already full.
    static func knowsYou(from read: Backend.Sources.KnowsYouRead) -> Flows.KnowsYou {
        var filled = switch read.level {
        case .well: 5
        case .better: 3
        case .little, .unknown: 1
        }
        if read.connectedSources >= 1, filled < meterSteps {
            filled += 1
        }
        return Flows.KnowsYou(filled: filled, steps: meterSteps, level: read.level)
    }

    /// The server list as ON-6 shows it: account sources the server offers (not coming soon, not unknown) and the
    /// on-phone ones a connector is registered for.
    static func map(_ listed: [Backend.Sources.Source], connectors: Set<String>) -> [Flows.ConnectSource] {
        listed.compactMap { source in
            guard let state = state(of: source.status) else { return nil }
            let group: Flows.SourceGroup
            let kind: Flows.SourceKind
            switch source.place {
            case .account where accountDoor(for: source) != nil:
                (group, kind) = (.yourOtherApps, .account)
            case .onPhone where connectors.contains(source.id):
                (group, kind) = (.onThisIphone, .onDevice)
            default:
                return nil
            }
            return Flows.ConnectSource(
                id: source.id, name: source.name, purpose: source.purpose, symbol: symbol(for: source.id),
                group: group, kind: kind, state: state
            )
        }
    }

    /// Only Google doors are guaranteed by this app's contract. Other account doors depend on server switches
    /// the list does not expose. Shared Google rows re-grant through the always-offered calendar sibling.
    /// Gmail is the exception: its scope is not in the calendar grant, and the server lists it as connectable
    /// only to people it is offered to (`SOURCE_CONNECT_GMAIL` or `SOURCE_CONNECT_GMAIL_USERS`), so it uses its own door.
    private static func accountDoor(for source: Backend.Sources.Source) -> String? {
        if source.id == "google_calendar" || source.id == "google_docs" || source.id == "gmail" {
            return source.id
        }
        return source.sharedGrant == "google" ? "google_calendar" : nil
    }

    private static func state(of status: Backend.Sources.Status) -> Flows.ConnectSource.State? {
        switch status {
        case .notConnected: .available
        case .connected, .syncing: .connected
        case .needsYou: .problem
        case .comingSoon, .unknown: nil
        }
    }

    /// The SF Symbol in the row's well: a small closed table by id, a generic one for anything else.
    static func symbol(for id: String) -> String {
        switch id {
        case "google_calendar": "calendar"
        case "google_docs": "doc.text"
        case "healthkit": "heart"
        case "gmail": "envelope"
        case "spotify": "music.note"
        case "youtube": "play.rectangle"
        default: "link"
        }
    }
}
