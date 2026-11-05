import SwiftUI

/// Only settings backed by the person's live account are offered in V0.
struct SettingsHubV0Page: View {
    static let rows: [SettingsRoute] = [.account]
    let open: (SettingsRoute) -> Void
    let back: () -> Void

    var body: some View {
        SettingsPageFrame(title: "settings", topPadding: RDimension.space2, back: back) {
            SettingsLabelledGroup {
                RSettingsGroup(inset: .afterIcon) {
                    ForEach(Self.rows, id: \.self) { page in
                        RSettingsRow(title: "account", symbol: RTab.you.symbol, trailing: .nav) { open(page) }
                            .accessibilityIdentifier("settings.row.account")
                    }
                }
            }
        }
    }
}
