import SwiftUI

/// GL.mount, R1 (Q-G, 3 Nov): each person's read gets its own page and load.
struct LiveGoalsRoot: View {
    @Environment(Platform.AppEnvironment.self) private var platform
    @Environment(\.shellTab) private var shellTab

    var body: some View {
        if let goals = platform.person?.goalsData {
            GoalsReadPage(data: goals)
                .id(ObjectIdentifier(goals))
                .task(id: shellTab.isShown) {
                    guard shellTab.isShown else { return }
                    await goals.load()
                }
        } else {
            RColor.backgroundCanvas.ignoresSafeArea()
        }
    }
}
