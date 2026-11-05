//
//  JournalScreens+Launcher.swift
//  The journal's screens in the launcher (T02): `-Screen journal -State <JournalScenario>`
//  opens JR-1 on `SampleJournalData` in that scenario. The design lab's "journal" page reads
//  the same `-State`, so the page can be opened headlessly before the app root's hook exists.
//
#if DEBUG
import SwiftUI

extension ScreenRegistry {
    static let journalScreens: [LaunchableScreen] = [
        LaunchableScreen(id: "journal", states: JournalScenario.allCases.map(\.rawValue) + ["briefMini"]) { arguments in
            AnyView(JournalLaunch(scenario: JournalScenario(rawValue: arguments.state) ?? .full, briefMini: arguments.state == "briefMini"))
        },
        LaunchableScreen(id: "JR-1", states: JournalScenario.allCases.map(\.rawValue) + ["briefMini"]) { arguments in
            AnyView(JournalLaunch(scenario: JournalScenario(rawValue: arguments.state) ?? .full, briefMini: arguments.state == "briefMini"))
        },
    ]
}

/// JR-1 on the sample data for one scenario, through the seam, the way the app will mount it.
struct JournalLaunch: View {
    @State private var data: SampleJournalData
    /// A player with no sound, so the card's body raises JR-2 here as it does on the live journal.
    @State private var playback = SamplePlayback(scenario: .briefPaperPaused, clock: ContinuousClock())
    @State private var shapes: BriefMiniLaunchStore?

    init(scenario: JournalScenario, briefMini: Bool = false) {
        _data = State(initialValue: SampleJournalData(scenario: scenario))
        _shapes = State(initialValue: briefMini ? BriefMiniLaunchStore() : nil)
    }

    var body: some View {
        JournalPageContainer(today: SampleJournalContent.today)
            .environment(\.journalData, data)
            .environment(\.playback, playback)
            .environment(\.briefShapes, shapes)
    }
}

private actor BriefMiniLaunchStore: Flows.BriefShapeStore {
    private var saved = Flows.BriefShapeRecord.fresh(briefID: SampleJournalContent.brief.id, at: Date())
        .applying(.started, at: Date())
        .applying(.progressed(seconds: 40, duration: 126), at: Date())

    func record(for briefID: String) -> Flows.BriefShapeRecord? {
        saved.briefID == briefID ? saved : nil
    }

    func note(_ event: Flows.BriefShapeRecord.Event, briefID: String) {
        if saved.briefID != briefID {
            saved = .fresh(briefID: briefID, at: Date())
        }
        saved = saved.applying(event, at: Date())
    }
}

/// Lab page "journal": JR-1 in the scenario `-State` names (default `full`).
struct JournalLabPage: View {
    var body: some View {
        let arguments = LaunchArguments.parse(ProcessInfo.processInfo.arguments)
        if arguments.unknown.isEmpty {
            JournalLaunch(scenario: JournalScenario(rawValue: arguments.state) ?? .full, briefMini: arguments.state == "briefMini")
        } else {
            // a flag the lab can't honour is shown, not ignored
            ScreenLauncher()
        }
    }
}

#Preview("journal · full") { JournalLaunch(scenario: .full) }
#Preview("journal · day one") { JournalLaunch(scenario: .dayOne) }
#endif
