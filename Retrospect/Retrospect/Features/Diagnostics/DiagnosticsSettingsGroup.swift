//
//  DiagnosticsSettingsGroup.swift
//  DG.6: the settings rows for reports: "send a report", which opens the sheet, and "shake to
//  send a report", the trigger's switch (docs/team/flows/diagnostics.md). One group the settings
//  page drops in; the page itself waits for phase 6, so this is shown on the lab page until then.
//
import SwiftUI

struct DiagnosticsSettingsGroup: View {
    @Environment(\.openSendReport) private var open
    @AppStorage(ShakePreference.key) private var shakeOn = ShakePreference.defaultValue
    #if DEBUG
    /// B.chat-motion (F129): DEBUG only, so the founder can compare the two send motions on his phone.
    @AppStorage(JournalSendMotion.debugKey) private var sendMotionB = false
    #endif

    var body: some View {
        RSettingsGroup {
            RSettingsRow(
                title: "send a report", subline: "tell us what went wrong, with what the app did", symbol: "paperplane",
                trailing: .nav, action: open
            )
            .accessibilityIdentifier("settings.sendReport")
            RSettingsRow(
                title: "shake to send a report", subline: shakeOn ? "shake the phone anywhere" : "off", symbol: "iphone.radiowaves.left.and.right",
                trailing: .toggle($shakeOn)
            )
            .accessibilityIdentifier("settings.shakeToReport")
            #if DEBUG
            RSettingsRow(
                title: "send motion: develop in place", subline: sendMotionB ? "B · develop in place" : "A · lift and place",
                symbol: "sparkles", trailing: .toggle($sendMotionB)
            )
            .accessibilityIdentifier("settings.debug.sendMotion")
            #endif
        }
    }
}
