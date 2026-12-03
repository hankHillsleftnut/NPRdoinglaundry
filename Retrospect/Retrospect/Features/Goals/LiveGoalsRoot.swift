import SwiftUI

/// GL.mount, R1 (Q-G, 3 Nov): each person's read gets its own page and load.
struct LiveGoalsRoot: View {
    @Environment(Platform.AppEnvironment.self) private var platform
    @Environment(\.shellTab) private var shellTab
    /// A7: coming back to the tab reads again at most once a minute.
    @State private var looks = LookThrottle()

    var body: some View {
        if let goals = platform.person?.goalsData {
            GoalsReadPage(data: goals)
                .id(ObjectIdentifier(goals))
                .task(id: shellTab.isShown) {
                    guard shellTab.isShown, looks.begin(for: goals) else { return }
                    await goals.load()
                    if !Self.settled(goals) || Task.isCancelled {
                        looks.forget()
                    }
                }
        } else {
            RColor.backgroundCanvas.ignoresSafeArea()
        }
    }

    /// The read the server gave (or its "nothing yet") is on the page; anything else is looked for again at the next show.
    static func settled(_ goals: LiveGoalsData) -> Bool {
        !goals.wentUnanswered && settled(goals.state)
    }

    static func settled(_ state: LiveGoalsData.State) -> Bool {
        switch state {
        case .content, .empty: true
        case .loading, .offline, .failed: false
        }
    }
}
