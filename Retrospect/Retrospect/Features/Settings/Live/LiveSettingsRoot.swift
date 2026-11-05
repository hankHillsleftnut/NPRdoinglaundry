import SwiftUI

struct LiveSettingsRoot: View {
    let leave: () -> Void
    @Environment(Platform.AppEnvironment.self) private var platform
    @State private var path: [SettingsRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            SettingsHubV0Page(account: platform.person?.accountData.state.account, open: { path.append($0) }, back: leave)
                .navigationDestination(for: SettingsRoute.self) { page in
                    if page == .dailyBrief, let data = platform.person?.accountData {
                        DailyBriefV0Page(data: data) { _ = path.popLast() }
                            .id(ObjectIdentifier(data))
                    } else if page == .account {
                        LiveAccountPage { _ = path.popLast() }
                    }
                }
        }
        .environment(\.rSheetHostAbove, false)
        .task(id: platform.person.map(ObjectIdentifier.init)) {
            await platform.person?.accountData.load()
        }
    }
}
