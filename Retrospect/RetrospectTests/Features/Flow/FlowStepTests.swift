@testable import Retrospect
import Testing

/// FLOW.host: the sample flow's edge table (SCREEN-MAP §3.1). Every step is reachable from the splash by
/// the table alone, every edge leads to a step that exists, nothing moves without a row, and the flow ends
/// at the last merged screen (getting ready has no forward row until the tease adds one).
struct FlowStepTests {
    /// Every step the table reaches from `start`, in the order it reaches them.
    private func walk(from start: FlowStep, table: [FlowEdge] = FlowEdge.table) -> [FlowStep] {
        var reached = [start]
        var current = start
        while let edge = table.first(where: { $0.from == current }), !reached.contains(edge.to) {
            reached.append(edge.to)
            current = edge.to
        }
        return reached
    }

    /// Steps merged ahead of the screens that lead to them (each starts its own walk until the missing
    /// screens add their rows). Empty since FLOW.edges joined privacy to connect: one walk, splash to
    /// getting ready.
    private static let waitingForAnIncomingRow: [FlowStep] = []

    @Test("from the splash the table walks every step, in the app's order (islands waiting for a row aside)")
    func everyStepReachable() {
        let walks = [walk(from: .splash)] + Self.waitingForAnIncomingRow.map { walk(from: $0) }
        #expect(walks.flatMap(\.self) == FlowStep.allCases)
        // an island really has no row into it yet: when connect adds one, it leaves the list
        for island in Self.waitingForAnIncomingRow {
            #expect(FlowEdge.table.contains { $0.to == island } == false, "\(island)")
        }
    }

    @Test("first home ends the first run: a price reaches it, and nothing leaves it (no forward row, no back)")
    func endsAtFirstHome() {
        #expect(FlowStep.next(from: .tease, event: .teaseEnded) == .paywall)
        #expect(FlowStep.next(from: .paywall, event: .subscribed) == .firstHome)
        #expect(FlowEdge.table.contains { $0.from == .firstHome } == false)
        for event in FlowEvent.allCases {
            #expect(FlowStep.next(from: .firstHome, event: event) == nil, "\(event)")
        }
        #expect(FlowStep.allCases.last == .firstHome)
    }

    @Test("each edge of the table is the move next(from:event:) makes")
    func eachEdgeMoves() {
        #expect(FlowEdge.table.count == 13)
        for edge in FlowEdge.table {
            #expect(FlowStep.next(from: edge.from, event: edge.event) == edge.to, "\(edge.from) \(edge.event)")
        }
        #expect(FlowStep.next(from: .splash, event: .signedIn) == .inviteGate)
        #expect(FlowStep.next(from: .inviteGate, event: .ticketTorn) == .youreIn)
        #expect(FlowStep.next(from: .youreIn, event: .begin) == .questions)
        #expect(FlowStep.next(from: .questions, event: .questionsDone) == .privacy)
        #expect(FlowStep.next(from: .privacy, event: .privacyDone) == .connect)
        #expect(FlowStep.next(from: .privacy, event: .back) == .questions)
        #expect(FlowStep.next(from: .connect, event: .connectDone) == .questionsRest)
        #expect(FlowStep.next(from: .connect, event: .connectBack) == .privacy)
        #expect(FlowStep.next(from: .questionsRest, event: .questionsDone) == .gettingReady)
        #expect(FlowStep.next(from: .questionsRest, event: .back) == .connect)
        #expect(FlowStep.next(from: .gettingReady, event: .episodeReady) == .tease)
        #expect(FlowStep.next(from: .tease, event: .teaseEnded) == .paywall)
        #expect(FlowStep.next(from: .paywall, event: .subscribed) == .firstHome)
    }

    @Test("connect (ON-6): continue and later both go on to the rest of the questions (change 44); back returns to privacy")
    func connectEdges() {
        #expect(FlowStep.next(from: .connect, event: .connectDone) == .questionsRest)
        #expect(FlowLaunch.parse(["-Flow", "sample", "-FlowStart", "questionsRest"]).start == .questionsRest)
        #expect(FlowStep.next(from: .connect, event: .connectBack) == .privacy)
        #expect(FlowLaunch.parse(["-Flow", "sample", "-FlowStart", "connect"]).start == .connect)
    }

    @Test("an event with no row moves nothing: no skipping ahead, no going back through the host")
    func noRowNoMove() {
        let rows = Set(FlowEdge.table.map { "\($0.from.rawValue).\($0.event.rawValue)" })
        for step in FlowStep.allCases {
            for event in FlowEvent.allCases where !rows.contains("\(step.rawValue).\(event.rawValue)") {
                #expect(FlowStep.next(from: step, event: event) == nil, "\(step) \(event)")
            }
        }
    }

    @Test("back leaves a page only where one is drawn: privacy to the questions, connect to privacy, the rest of the questions to connect")
    func backOnlyWhereDrawn() {
        #expect(FlowStep.next(from: .privacy, event: .back) == .questions)
        #expect(FlowStep.next(from: .questionsRest, event: .back) == .connect)
        for step in FlowStep.allCases where step != .privacy && step != .questionsRest {
            #expect(FlowStep.next(from: step, event: .back) == nil, "\(step)")
        }
        for step in FlowStep.allCases where step != .connect {
            #expect(FlowStep.next(from: step, event: .connectBack) == nil, "\(step)")
        }
    }

    @Test("one edge per step and event, so every hand-off has exactly one place to go")
    func deterministic() {
        let rows = FlowEdge.table.map { "\($0.from.rawValue).\($0.event.rawValue)" }
        #expect(Set(rows).count == rows.count)
    }

    @Test("debug: the icon opens the sample flow only once the build was opted in with -Flow sample; any explicit flag wins")
    func iconLaunchOpensTheSampleFlow() {
        let app = "/private/var/containers/Bundle/Application/X/Retrospect.app/Retrospect"
        // never by default: no arguments on a build never opted in (fresh install, Xcode's plain Run, a UI
        // test's XCUIApplication) is the live app
        #expect(FlowLaunch.resolve([app], environment: [:], optedIn: false).isRequested == false)
        // the icon, once opted in: the sample flow
        #expect(FlowLaunch.resolve([app], environment: [:], optedIn: true) == FlowLaunch(isRequested: true, start: nil))
        // explicit arguments win, opted in or not
        for optedIn in [false, true] {
            #expect(FlowLaunch.resolve([app, "-Flow", "live"], environment: [:], optedIn: optedIn).isRequested == false)
            #expect(
                FlowLaunch.resolve([app, "-Flow", "sample", "-FlowStart", "questions"], environment: [:], optedIn: optedIn)
                    == FlowLaunch(isRequested: true, start: .questions)
            )
            #expect(FlowLaunch.resolve([app, "-Screen", "PI0", "-State", "splash"], environment: [:], optedIn: optedIn).isRequested == false)
            #expect(FlowLaunch.resolve([app, "-DesignLab"], environment: [:], optedIn: optedIn).isRequested == false)
            #expect(FlowLaunch.resolve([app, "-OldHome"], environment: [:], optedIn: optedIn).isRequested == false)
            // any flag counts as "something else was asked", including one Xcode may add on its own (unchecked on iOS)
            #expect(FlowLaunch.resolve([app, "-NSDocumentRevisionsDebugMode", "YES"], environment: [:], optedIn: optedIn).isRequested == false)
        }
        // a test host never opens it, even opted in
        #expect(FlowLaunch.resolve([app], environment: ["XCTestConfigurationFilePath": "/x"], optedIn: true).isRequested == false)
        #expect(FlowLaunch.resolve([app], environment: ["XCTestSessionIdentifier": "x"], optedIn: true).isRequested == false)
        // and this test process itself (a test host) is not in the sample flow
        #expect(FlowLaunch.current.isRequested == false)
    }

    @Test("the icon opt-in: -Flow sample turns it on, any other explicit -Flow turns it off, no -Flow keeps it")
    func iconOptInOnAndOff() {
        let app = "/Retrospect.app/Retrospect"
        // on: the Core Flow scheme
        #expect(FlowLaunch.iconOptIn(after: [app, "-Flow", "sample"], was: false))
        // off: the plain scheme's -Flow live (the way back without removing the app), and #248's -Flow demo
        #expect(FlowLaunch.iconOptIn(after: [app, "-Flow", "live"], was: true) == false)
        #expect(FlowLaunch.iconOptIn(after: [app, "-Flow", "demo"], was: true) == false)
        #expect(FlowLaunch.iconOptIn(after: [app, "-Flow"], was: true) == false)
        // kept: the icon, a link or a notification (no arguments), or other flags
        #expect(FlowLaunch.iconOptIn(after: [app], was: true))
        #expect(FlowLaunch.iconOptIn(after: [app], was: false) == false)
        #expect(FlowLaunch.iconOptIn(after: [app, "-Screen", "PI0"], was: true))
        // the last -Flow wins, as in parse
        #expect(FlowLaunch.iconOptIn(after: [app, "-Flow", "sample", "-Flow", "live"], was: false) == false)
        #expect(FlowLaunch.iconOptIn(after: [app, "-Flow", "live", "-Flow", "sample"], was: false))
        // the whole path: opted in, one plain-scheme run, then the icon opens the live app again
        let afterPlainRun = FlowLaunch.iconOptIn(after: [app, "-Flow", "live"], was: true)
        #expect(FlowLaunch.resolve([app], environment: [:], optedIn: afterPlainRun).isRequested == false)
    }

    @Test("-Flow sample turns the host on; -FlowStart names a step; anything else is ignored")
    func launchArguments() {
        #expect(FlowLaunch.parse([]) == FlowLaunch())
        #expect(FlowLaunch.parse(["-Flow", "sample"]) == FlowLaunch(isRequested: true, start: nil))
        #expect(FlowLaunch.parse(["-Flow", "live"]).isRequested == false)
        #expect(FlowLaunch.parse(["-Flow"]).isRequested == false)
        #expect(FlowLaunch.parse(["-Flow", "sample", "-FlowStart", "questions"]) == FlowLaunch(isRequested: true, start: .questions))
        #expect(FlowLaunch.parse(["-Flow", "sample", "-FlowStart", "privacy"]).start == .privacy)
        // the Core Flow scheme's reset
        #expect(FlowLaunch.parse(["-Flow", "sample", "-FlowStart", "splash"]) == FlowLaunch(isRequested: true, start: .splash))
        #expect(FlowLaunch.parse(["-Flow", "sample", "-FlowStart", "paywall"]).start == .paywall)
        #expect(FlowLaunch.parse(["-Flow", "sample", "-FlowStart", "firstHome"]).start == .firstHome)
        #expect(FlowLaunch.parse(["-Flow", "sample", "-FlowStart", "nowhere"]).start == nil)
        #expect(FlowLaunch.parse(["-Screen", "PI0", "-State", "splash"]).isRequested == false)
    }
}
