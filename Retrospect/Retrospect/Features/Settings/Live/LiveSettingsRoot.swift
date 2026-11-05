import SwiftUI

struct LiveSettingsRoot: View {
    let leave: () -> Void
    @Environment(Platform.AppEnvironment.self) private var platform
    @State private var path: [SettingsRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            SettingsHubV0Page(open: { path.append($0) }, back: leave)
                .navigationDestination(for: SettingsRoute.self) { page in
                    if page == .account {
                        LiveAccountPage { _ = path.popLast() }
                    } else if let sources = platform.person?.sources {
                        SettingsDestinations.view(
                            for: page,
                            in: .init(
                                sources: sources, open: { path.append($0) }, back: { _ = path.popLast() },
                                close: { route in
                                    if path.last == route {
                                        _ = path.popLast()
                                    }
                                }
                            )
                        )
                    }
                }
        }
        .environment(\.rSheetHostAbove, false)
    }
}
