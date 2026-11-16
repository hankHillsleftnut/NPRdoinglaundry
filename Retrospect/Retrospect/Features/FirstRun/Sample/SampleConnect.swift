//
//  SampleConnect.swift
//  CN.connect: ON-6 on sample data. The rows are the founder's list (decision 5: google, health,
//  calendar, contacts) as far as Paper draws them (2190-0): calendar (already connected), health and
//  google, with Paper's words and symbols. Contacts waits for its drawing (QUESTION Q1). A connect
//  lands at once: Paper draws a row at rest and a row connected, nothing in between (Q3). Nothing
//  leaves the phone and nothing is asked of iOS. Debug builds only (sandbox fence, #205): the live
//  source plugs in behind `Flows.Connect`.
//
#if DEBUG
import Foundation
import Observation

/// The launcher's ON-6 state (`-Screen first-run -State connect`).
enum ConnectScenario: String, CaseIterable {
    /// Calendar connected, health and google to connect (Paper 2190-0).
    case connect
    /// Every sample source connected: the meter at 3 of 6 and continue showing (QA: the state past
    /// 50% without tapping). 4–6 of 6 need sources Paper doesn't draw yet (founder Q1).
    case connectAll = "connect-3of6"
    /// F263: nothing connected yet ("continue" disabled with its reason).
    case connectNone = "connect-none"
    /// F263: nothing connected, and the first connect fails (the calm line), the retry lands.
    case connectFailsOnce = "connect-fails-once"
    /// F263's film: as `connect-fails-once`, played by itself: continue tried with nothing connected, a google
    /// connect that fails, the retry that lands, then continue.
    case connectWalkthrough = "connect-walkthrough"
}

@MainActor
@Observable
final class SampleConnect: Flows.Connect {
    /// Paper's meter is `c:knows-you-meter/1-of-6`: six steps, one per source it was drawn for.
    static let meterSteps = 6

    /// Paper 2190-0's rows in the founder's list, in Paper's order.
    static let rows: [Flows.ConnectSource] = [
        Flows.ConnectSource(
            id: "apple_calendar",
            name: "calendar",
            purpose: "your days, and who's in them",
            symbol: "calendar",
            group: .onThisIphone,
            kind: .onDevice,
            state: .connected
        ),
        Flows.ConnectSource(
            id: "apple_health",
            name: "health",
            purpose: "sleep, steps and workouts",
            symbol: "heart",
            group: .onThisIphone,
            kind: .onDevice,
            state: .available
        ),
        Flows.ConnectSource(
            id: "google",
            name: "google",
            purpose: "calendar, gmail and drive",
            symbol: "envelope",
            group: .yourOtherApps,
            kind: .account,
            state: .available
        ),
    ]

    private(set) var sources: [Flows.ConnectSource]
    /// Ids `connect` refuses, so a test can walk the not-connected path. Empty in the app.
    @ObservationIgnored private let refuses: Set<String>
    /// Connects that fail before one lands (the launcher's `connect-fails-once`).
    @ObservationIgnored private var failsLeft: Int
    private(set) var lastFailure: Flows.ConnectFailure?
    /// How many connects were asked for (tests).
    @ObservationIgnored private(set) var connectCalls = 0

    init(scenario: ConnectScenario = .connect, refuses: Set<String> = []) {
        switch scenario {
        case .connect: sources = Self.rows
        case .connectAll, .connectNone, .connectFailsOnce, .connectWalkthrough:
            let state: Flows.ConnectSource.State = scenario == .connectAll ? .connected : .available
            sources = Self.rows.map { row in
                var row = row
                row.state = state
                return row
            }
        }
        self.refuses = refuses
        failsLeft = scenario == .connectFailsOnce || scenario == .connectWalkthrough ? 1 : 0
    }

    var knowsYou: Flows.KnowsYou {
        Flows.KnowsYou(filled: sources.count(where: { $0.state == .connected }), steps: Self.meterSteps)
    }

    func connect(_ id: Flows.ConnectSource.ID) async -> Flows.ConnectOutcome {
        connectCalls += 1
        lastFailure = nil
        guard failsLeft == 0, !refuses.contains(id), let index = sources.firstIndex(where: { $0.id == id }) else {
            failsLeft = max(failsLeft - 1, 0)
            lastFailure = .couldNotConnect
            return .notConnected
        }
        sources[index].state = .connected
        return .connected
    }
}
#endif
