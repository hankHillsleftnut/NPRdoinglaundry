//
//  LiveConnectData.swift
//  CN.google: ON-6's live seam, built per signed-in person. The sources and the knows-you meter come from the
//  server (`GET /v2/sources`, `GET /v2/knows-you`); an account source connects through the system sign-in sheet
//  (`POST /v2/sources/:id/connect`), an on-phone one through a registered `OnDeviceConnector`. After `stop()`
//  nothing is read or changed, a sheet that returns late changes nothing, and the shown list is erased.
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
    /// One attempt per source at a time: a second tap gets the first's outcome.
    @ObservationIgnored private var running: [String: Task<Flows.ConnectOutcome, Never>] = [:]

    init(
        client: any Backend.Sending, signIn: any AccountSignIn, reachability: any Backend.Reachability,
        deviceConnectors: [any OnDeviceConnector] = []
    ) {
        self.client = client
        self.signIn = signIn
        self.reachability = reachability
        connectors = Dictionary(deviceConnectors.map { ($0.sourceID, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The person signed out: the list and meter are erased and nothing more is read or changed.
    func stop() {
        stopped = true
        generation += 1
        sources = []
        knowsYou = Flows.KnowsYou(filled: 1, steps: Self.meterSteps, level: .little)
        lastFailure = nil
        for task in running.values {
            task.cancel()
        }
        running = [:]
    }

    // MARK: Reading

    func refresh() async {
        guard !stopped else { return }
        generation += 1
        let mine = generation
        guard let listed = try? await client.send(Backend.Endpoints.GetSources()) else { return }
        let meter = try? await client.send(Backend.Endpoints.GetKnowsYou())
        // Only the newest look is shown, and never after stop().
        guard !stopped, mine == generation else { return }
        sources = Self.map(listed.sources, connectors: Set(connectors.keys))
        if let meter {
            knowsYou = Self.knowsYou(from: meter)
        }
    }

    // MARK: Connecting

    func connect(_ id: Flows.ConnectSource.ID) async -> Flows.ConnectOutcome {
        guard !stopped else { return .notConnected }
        if let existing = running[id] {
            return await existing.value
        }
        let task = Task { await attempt(id) }
        running[id] = task
        let outcome = await task.value
        if !stopped {
            running[id] = nil
        }
        return outcome
    }

    private func attempt(_ id: String) async -> Flows.ConnectOutcome {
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
        guard await reachability.isOnline else {
            lastFailure = .offline
            return .notConnected
        }
        mark(source.id, as: .connecting)
        let started: Backend.Sources.Started
        do {
            started = try await client.send(Backend.Endpoints.ConnectSourceStart(id: source.id))
        } catch {
            return failed(source, offline: (error as? Backend.Failure)?.kind == .offline)
        }
        guard !stopped else { return .notConnected }
        guard started.mode == .browser, let url = started.authorizationUrl, Self.canOpen(url) else {
            return failed(source)
        }
        let result = await signIn.run(url: url)
        guard !stopped else { return .notConnected }
        switch result {
        case .cancelled:
            restore(source)
            return .notConnected
        case .failed:
            return failed(source)
        case let .finished(_, status):
            guard status == "syncing" else { return failed(source) }
            await refresh()
            return finish(source)
        }
    }

    /// `.connected` when the re-read list now shows the source connected; otherwise the row goes back as it was.
    private func finish(_ source: Flows.ConnectSource) -> Flows.ConnectOutcome {
        guard !stopped else { return .notConnected }
        if sources.first(where: { $0.id == source.id })?.state == .connected {
            return .connected
        }
        restore(source)
        return .notConnected
    }

    private func failed(_ source: Flows.ConnectSource, offline: Bool = false) -> Flows.ConnectOutcome {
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
            case .account:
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

    private static func state(of status: Backend.Sources.Status) -> Flows.ConnectSource.State? {
        switch status {
        case .notConnected: .available
        case .connected, .syncing: .connected
        case .needsYou: .problem
        case .comingSoon, .unknown: nil
        }
    }

    /// The SF Symbol in the row's well: a small closed table by id, a generic one for anything else.
    private static func symbol(for id: String) -> String {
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
