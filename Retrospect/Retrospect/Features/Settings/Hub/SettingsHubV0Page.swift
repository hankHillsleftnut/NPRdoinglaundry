import SwiftUI

/// Only settings backed by the person's live account are offered in V0.
struct SettingsHubV0Page: View {
    static let rows: [SettingsRoute] = [.dailyBrief, .account]
    let account: Flows.Account?
    let open: (SettingsRoute) -> Void
    let back: () -> Void

    var body: some View {
        SettingsPageFrame(title: "settings", topPadding: RDimension.space2, back: back) {
            SettingsLabelledGroup(label: "your brief") {
                RSettingsRow(title: "daily brief", symbol: "sun.horizon", trailing: .value(Self.briefValue(account?.briefEnabled))) {
                    open(.dailyBrief)
                }
                .accessibilityIdentifier("settings.row.dailyBrief")
            }
            SettingsLabelledGroup {
                RSettingsGroup(inset: .afterIcon) {
                    RSettingsRow(title: "account", symbol: RTab.you.symbol, trailing: .nav) { open(.account) }
                        .accessibilityIdentifier("settings.row.account")
                }
            }
        }
    }

    static func briefValue(_ enabled: Bool?) -> String {
        switch enabled {
        case true?: "on"
        case false?: "off"
        case nil: ""
        }
    }
}
