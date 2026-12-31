//
//  UsageSharingGroup.swift
//  "help improve retro" (contract 00 §5b): the one switch for whether the app sends which pages were opened and
//  which buttons were tapped. On unless the person turns it off; stored on the phone. Off applies at once:
//  nothing more is sent and what was waiting is dropped (`Platform.AppEnvironment.usageSharingChanged`).
//  A group of its own, so the privacy page drops it in with one line.
//
import SwiftUI

struct UsageSharingGroup: View {
    @AppStorage(Platform.Diagnostics.UsagePreference.key) private var isOn = Platform.Diagnostics.UsagePreference.defaultValue
    /// Optional: previews and sample pages have no platform, and the switch still moves there.
    @Environment(Platform.AppEnvironment.self) private var platform: Platform.AppEnvironment?

    static let title = "help improve retro"
    static let subline = "sends which pages you open and which buttons you tap. never your words."

    var body: some View {
        RSettingsGroup {
            SettingsSwitchRow(title: Self.title, subline: Self.subline, isOn: $isOn)
                .accessibilityIdentifier("privacy.helpImprove")
        }
        .onChange(of: isOn) { _, isOn in
            platform?.usageSharingChanged(to: isOn)
        }
    }
}

#if DEBUG
#Preview("help improve retro") {
    UsageSharingGroup()
        .background(RColor.backgroundCanvas)
}
#endif
