//
//  GoalsScreens+Launcher.swift
//  V2 lane 5 (plan-v2.md §3): GL-1 goals and GL-2 one goal, opened with
//  `-Screen GL-<n> -State <state> -Data sample`. Dark: listed here and nowhere in the release root.
//
//  GL-1 `rest`: the tab page on SampleGoals with the tab bar under it (goals selected). The bar is the
//  real RTabBar standing in for the shell's: picking another tab shows the plain canvas, as the shell
//  does for a tab with nothing built, and picking goals again comes back to the page as it was.
//  GL-2 `rest`: the same stack with "ship the first version" pushed, so back lands on GL-1. A pushed
//  page hides the tab bar. Only the goal Paper draws a GL-2 for opens; the other cards are plain. Your-words rows open JR-4 only when a group registers it
//  (YO-D14 rule);
//  until then they are plain rows.
//
#if DEBUG
import SwiftUI

enum GoalsScreens: ScreenGroup {
    static let name = "goals"
    static let screens: [LaunchableScreen] = [
        // G.goal-rings (change 16): the live tab's page (GoalsReadPage) on a scripted read, every state
        LaunchableScreen(id: "GL-0", states: GoalsReadScenario.allCases.map(\.rawValue)) { arguments in
            AnyView(GoalsReadLaunch(scenario: GoalsReadScenario(rawValue: arguments.state) ?? .full))
        },
        LaunchableScreen(id: "GL-1", states: ["rest"]) { _ in
            AnyView(GoalsLaunch(path: []))
        },
        LaunchableScreen(id: "GL-2", states: ["rest"]) { _ in
            AnyView(GoalsLaunch(path: [.goal(id: "goal.ship")]))
        },
    ]
}

/// GL-0's states: the read as the door answers it.
enum GoalsReadScenario: String, CaseIterable {
    case loading, full, empty, offline, error

    /// A read shaped like a live one: four lines, each with its quote, and a guess.
    static let sample = Backend.Goals.ReadOut(read: .init(asOf: .distantPast, lines: [
        .init(key: "wants", text: "You want to help people become the best version of themselves.", guess: false, basedOn: [
            .init(kind: "excerpt", at: .distantPast, text: "I want to I want I wanna help people"),
        ]),
        .init(
            key: "shootingToward",
            text: "You are heading toward starting your own company, and said \"I'd regret not trying now.\"",
            guess: false,
            basedOn: [.init(kind: "excerpt", at: .distantPast, text: "I'd regret not trying now.")]
        ),
        .init(key: "whereTheyAre", text: "You said \"two investor calls this week\" and a pitch draft is half done.", guess: false, basedOn: [
            .init(kind: "entry", at: .distantPast, text: "two investor calls this week"),
        ] + recentEntries),
        .init(key: "couldAchieve", text: "You could find the right investment partner.", guess: true, basedOn: []),
    ]))

    /// F536: your own words the goal rests on over the last four weeks (days back from today, one moment each), so the
    /// card's calendar has a hot goal's shape: building, and busiest this week.
    private static let recentEntries: [Backend.Goals.Evidence] = [
        0, 0, 0, 1, 1, 2, 2, 2, 3, 4, 4, 5, 6, 6, 8, 9, 9, 11, 12, 13, 13, 15, 17, 20, 22, 25,
    ].enumerated().map { index, back in
        .init(kind: GoalRing.ownWords, at: Calendar.current.date(byAdding: .day, value: -back, to: .now) ?? .now, text: "entry \(index)")
    }
}

/// A read that answers as the scenario says (loading never answers).
private actor ScriptedGoalsRead: Platform.Repositories.GoalsReading {
    let scenario: GoalsReadScenario

    init(scenario: GoalsReadScenario) {
        self.scenario = scenario
    }

    func close() {}
    func lastRead() -> Backend.Goals.ReadOut? { nil }

    func read() async throws -> Backend.Goals.ReadOut {
        switch scenario {
        case .loading:
            try await Task.sleep(for: .seconds(3600))
            throw CancellationError()
        case .full: return GoalsReadScenario.sample
        case .empty: return .init(read: nil)
        case .offline: throw Backend.Failure(.offline)
        case .error: throw Backend.Failure(.internal)
        }
    }
}

/// The live goals page over the tab bar, on a scripted read.
struct GoalsReadLaunch: View {
    @State private var data: LiveGoalsData
    @State private var tab = RTab.goals

    init(scenario: GoalsReadScenario) {
        _data = State(initialValue: LiveGoalsData(repository: ScriptedGoalsRead(scenario: scenario)))
    }

    var body: some View {
        VStack(spacing: RDimension.space0) {
            GoalsReadPage(data: data)
                .task { await data.load() }
            RTabBar(selection: $tab)
        }
        .background(RColor.backgroundCanvas.ignoresSafeArea())
    }
}

/// The goals stack over the tab bar, on the sample.
struct GoalsLaunch: View {
    let path: [GoalsRoute]
    @State private var model = GoalsModel(data: SampleGoals())
    @State private var tab = RTab.goals
    @State private var pushed: Bool

    init(path: [GoalsRoute]) {
        self.path = path
        // GL-2 opens pushed: no tab bar on the first frame
        _pushed = State(initialValue: !path.isEmpty)
    }

    var body: some View {
        VStack(spacing: RDimension.space0) {
            ZStack {
                GoalsStack(model: model, path: path, entryPage: entryPage, canOpen: SampleGoals.drawnDetails.contains) { isPushed in
                    withAnimation(RMotion.settle) { pushed = isPushed }
                }
                .opacity(tab == .goals ? 1 : 0)
                .allowsHitTesting(tab == .goals)
                .accessibilityHidden(tab != .goals)
                if tab != .goals {
                    RColor.backgroundCanvas
                }
            }
            if !pushed {
                RTabBar(selection: $tab)
            }
        }
        .background(RColor.backgroundCanvas.ignoresSafeArea())
    }

    /// JR-4 when a group registers it (pushed on the goals stack); nil (plain rows) until then.
    private var entryPage: ((String) -> AnyView)? {
        guard let jr4 = ScreenRegistry.screen("JR-4") else { return nil }
        // DEBUG stand-in: the launcher opens JR-4's own sample entry; the entry id reaches JR-4 at wiring
        return { _ in jr4.build(LaunchArguments()) }
    }
}
#endif
