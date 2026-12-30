import SwiftUI

struct LiveSettingsRoot: View {
    let leave: () -> Void
    @Environment(Platform.AppEnvironment.self) private var platform
    @State private var path: [SettingsRoute] = []
    @State private var goodbye = false
    @State private var inviting = false
    /// Whether this person was given codes (F262: everyone let in is, unless referrals are off); the row waits for it.
    @State private var hasInvites = false

    var body: some View {
        NavigationStack(path: $path) {
            LiveSettingsHub(open: { path.append($0) }, openInvite: hasInvites ? { inviting = true } : nil, back: leave)
                .navigationDestination(for: SettingsRoute.self) { page in
                    if page == .dailyBrief, let data = platform.person?.accountData {
                        DailyBriefV0Page(data: data) { _ = path.popLast() }
                            .id(ObjectIdentifier(data))
                            .shellMiniPlayerRoom()
                    } else if page == .account {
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
                .navigationDestination(isPresented: $inviting) {
                    LiveInvitePage { inviting = false }
                }
        }
        .environment(\.rSheetHostAbove, false)
        .recordsScreen(.settings)
        .environment(\.accountGoodbye, $goodbye)
        .overlay {
            // account deleted: the goodbye covers the stack until the session ends and the root swaps to the splash
            if goodbye {
                GoodbyeView().transition(.opacity.animation(RMotion.standard(RNumber.motionDurationBase)))
            }
        }
        .animation(RMotion.standard(RNumber.motionDurationBase), value: goodbye)
        .task(id: platform.person.map(ObjectIdentifier.init)) {
            await platform.person?.accountData.load()
        }
        .task(id: platform.person.map(ObjectIdentifier.init)) {
            let client = platform.client
            let list = InviteListModel { try await client.send(Backend.Endpoints.InvitesMine()) }
            await list.load()
            hasInvites = SettingsHubV0Page.showsInvite(list.state)
        }
    }
}
