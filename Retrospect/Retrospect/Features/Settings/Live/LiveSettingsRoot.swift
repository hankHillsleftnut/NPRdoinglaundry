import SwiftUI

struct LiveSettingsRoot: View {
    let leave: () -> Void
    @State private var path: [SettingsRoute] = []
    @State private var inviting = false

    var body: some View {
        NavigationStack(path: $path) {
            SettingsHubV0Page(open: { path.append($0) }, openInvite: { inviting = true }, back: leave)
                .navigationDestination(for: SettingsRoute.self) { page in
                    if page == .account {
                        LiveAccountPage { _ = path.popLast() }
                    }
                }
                .navigationDestination(isPresented: $inviting) {
                    LiveInvitePage { inviting = false }
                }
        }
        .environment(\.rSheetHostAbove, false)
    }
}
