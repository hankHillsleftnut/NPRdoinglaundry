import SwiftUI

/// Only settings backed by the person's live account are offered in V0.
struct SettingsHubV0Page: View {
    struct Row: Equatable {
        let title: String
        let symbol: String
        let identifier: String
    }

    /// The rows the body draws, in order. The body builds from this, so the constant and the screen cannot drift apart.
    static let rows: [SettingsRoute] = [.dailyBrief, .sources, .account]
    /// The kept account, for the value the brief row shows.
    var account: Flows.Account?
    let open: (SettingsRoute) -> Void
    /// The invite row (ST.invite) opens a page of its own on the live root, not a settings route. F254: nil while
    /// the person has no codes to pass on (the founder is the only one giving out codes for now): no row at all.
    var openInvite: (() -> Void)?
    let back: () -> Void

    var body: some View {
        SettingsPageFrame(title: "settings", topPadding: RDimension.space2, back: back) {
            SettingsLabelledGroup {
                RSettingsGroup(inset: .afterIcon) {
                    ForEach(Self.rows, id: \.self) { page in
                        if let row = Self.row(for: page) {
                            RSettingsRow(title: row.title, symbol: row.symbol, trailing: Self.trailing(for: page, account: account)) { open(page) }
                                .accessibilityIdentifier(row.identifier)
                        }
                    }
                    if let openInvite {
                        RSettingsRow(title: "invite someone", symbol: "envelope", trailing: .nav, action: openInvite)
                            .accessibilityIdentifier("settings.row.invite")
                    }
                }
            }
        }
    }

    /// F254: the invite row shows only when there is a code to send (an unused invite, with or without its link yet).
    static func showsInvite(_ state: InviteListState) -> Bool {
        switch state {
        case .content, .notReady: true
        case .loading, .noneYet, .noneLeft, .offline, .failed: false
        }
    }

    static func row(for page: SettingsRoute) -> Row? {
        switch page {
        case .dailyBrief: Row(title: "daily brief", symbol: "sun.horizon", identifier: "settings.row.dailyBrief")
        case .sources: Row(title: "sources", symbol: "circle.grid.2x2", identifier: "settings.row.sources")
        case .account: Row(title: "account", symbol: RTab.you.symbol, identifier: "settings.row.account")
        case .source, .privacy, .howStraight, .voice, .learned: nil
        }
    }

    /// The brief row shows whether the brief is on; every other row is plain navigation.
    static func trailing(for page: SettingsRoute, account: Flows.Account?) -> RSettingsRow.Trailing {
        page == .dailyBrief ? .value(briefValue(account?.briefEnabled)) : .nav
    }

    static func briefValue(_ enabled: Bool?) -> String {
        switch enabled {
        case true?: "on"
        case false?: "off"
        case nil: ""
        }
    }
}
