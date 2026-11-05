import Foundation
import Observation

/// ST.sources: one person's settings list. Connect is shared with onboarding; unavailable doors never send.
@MainActor
@Observable
final class LiveSourcesData: Flows.SourcesData {
    private(set) var sources: [Flows.Settings.Source] = []
    private(set) var lastFailure: Flows.ConnectFailure?
    private var readFailed = false
    @ObservationIgnored private var failureFromRead = false
    var notice: String? {
        lastFailure?.sourceNotice ?? (readFailed ? "can't reach retro right now. try again." : nil)
    }

    let capabilities = Flows.SourcesCapabilities(canSync: false, canDisconnect: false, canDeleteData: false)

    @ObservationIgnored private let client: any Backend.Sending
    @ObservationIgnored private let connectData: LiveConnectData
    @ObservationIgnored private let reachability: any Backend.Reachability
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private var stopped = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var running: [String: Task<Void, Never>] = [:]

    init(
        client: any Backend.Sending, connect: LiveConnectData, reachability: any Backend.Reachability,
        now: @escaping () -> Date = Date.init, calendar: Calendar = .current
    ) {
        self.client = client
        connectData = connect
        self.reachability = reachability
        self.now = now
        self.calendar = calendar
    }

    func refresh() async {
        guard !stopped else { return }
        generation += 1
        let mine = generation
        let online = await reachability.isOnline
        guard !stopped, mine == generation else { return }
        guard online else {
            lastFailure = .offline
            failureFromRead = true
            return
        }
        do {
            let list = try await client.send(Backend.Endpoints.GetSources())
            guard !stopped, mine == generation else { return }
            readFailed = false
            if failureFromRead {
                lastFailure = nil
                failureFromRead = false
            }
            sources = map(list.sources, now: now(), calendar: calendar)
        } catch {
            guard !stopped, mine == generation else { return }
            readFailed = true
            if (error as? Backend.Failure)?.kind == .offline {
                lastFailure = .offline
                failureFromRead = true
            }
        }
    }

    func connect(_ id: String) async {
        guard !stopped, source(id)?.canConnect == true else { return }
        if let existing = running[id] {
            await existing.value
            return
        }
        let task = Task { await attempt(id) }
        running[id] = task
        await task.value
        if !stopped {
            running[id] = nil
        }
    }

    private func attempt(_ id: String) async {
        failureFromRead = false
        guard await reachability.isOnline else {
            if !stopped {
                lastFailure = .offline
            }
            return
        }
        guard !stopped else { return }
        lastFailure = nil
        // Settings can open first, or its list can be newer than onboarding's.
        if !connectData.sources.contains(where: { $0.id == id }) {
            await connectData.refresh()
        }
        guard !stopped else { return }
        guard connectData.sources.contains(where: { $0.id == id }) else {
            lastFailure = .couldNotConnect
            return
        }
        _ = await connectData.connect(id)
        guard !stopped else { return }
        lastFailure = connectData.lastFailure
        await refresh()
    }

    func sync(_: String) async {}
    func disconnect(_: String) async {}
    func deleteData(of _: String) async {}

    func stop() {
        stopped = true
        generation += 1
        sources = []
        lastFailure = nil
        readFailed = false
        failureFromRead = false
        for task in running.values {
            task.cancel()
        }
        running = [:]
    }

    private func map(_ listed: [Backend.Sources.Source], now: Date, calendar: Calendar) -> [Flows.Settings.Source] {
        listed.compactMap { source in
            let canConnect = connectData.canConnect(source)
            let status: Flows.Settings.SourceStatus
            switch source.status {
            case .connected: status = .connected
            case .syncing: status = .syncing
            case .needsYou: status = .needsYou
            case .notConnected:
                guard canConnect else { return nil }
                status = .notConnected
            case .comingSoon, .unknown: return nil
            }
            return Flows.Settings.Source(
                id: source.id, name: source.name,
                purpose: status == .needsYou ? source.problem ?? source.purpose : source.purpose,
                symbol: LiveConnectData.symbol(for: source.id), status: status,
                reads: source.reads, helpsMeSee: source.helpsMeSee,
                lastRead: LastRead.words(from: source.lastReadAt, now: now, calendar: calendar), canConnect: canConnect
            )
        }
    }
}
