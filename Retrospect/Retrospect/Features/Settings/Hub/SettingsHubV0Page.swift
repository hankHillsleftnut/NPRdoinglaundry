import SwiftUI

/// Only settings backed by the person's live account are offered in V0.
struct SettingsHubV0Page: View {
    struct Row: Equatable {
        let title: String
        let symbol: String
        let identifier: String
    }

    static let rows: [SettingsRoute] = [.sources, .account]
    let open: (SettingsRoute) -> Void
    /// The invite row (ST.invite) opens a page of its own on the live root, not a settings route.
    var openInvite: () -> Void = {}
    let back: () -> Void

    var body: some View {
        SettingsPageFrame(title: "settings", topPadding: RDimension.space2, back: back) {
            SettingsLabelledGroup {
                RSettingsGroup(inset: .afterIcon) {
                    ForEach(Self.rows, id: \.self) { page in
                        if let row = Self.row(for: page) {
                            RSettingsRow(title: row.title, symbol: row.symbol, trailing: .nav) { open(page) }
                                .accessibilityIdentifier(row.identifier)
                        }
                    }
                    RSettingsRow(title: "invite someone", symbol: "envelope", trailing: .nav, action: openInvite)
                        .accessibilityIdentifier("settings.row.invite")
                }
            }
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
}
