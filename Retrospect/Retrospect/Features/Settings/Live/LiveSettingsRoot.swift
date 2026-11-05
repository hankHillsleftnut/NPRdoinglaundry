import SwiftUI

struct LiveSettingsRoot: View {
    let leave: () -> Void
    @State private var path: [SettingsRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            SettingsHubV0Page(open: { path.append($0) }, back: leave)
                .navigationDestination(for: SettingsRoute.self) { page in
                    if page == .account {
                        LiveAccountPage { _ = path.popLast() }
                    }
                }
        }
        .environment(\.rSheetHostAbove, false)
    }
}
