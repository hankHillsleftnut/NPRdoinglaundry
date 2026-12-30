//
//  DiagnosticsSettingsGroup.swift
//  DG.6: the settings rows for reports: "send a report", which opens the sheet, and "shake to
//  send a report", the trigger's switch (docs/team/flows/diagnostics.md). One group the settings
//  page drops in; the page itself waits for phase 6, so this is shown on the lab page until then.
//  29 Dec: "what's going on?" leads the group (contract 00 §5c): a line of the person's own words. The
//  two rows say which is which: this one is words only, a report carries what the app did.
//
import SwiftUI

struct DiagnosticsSettingsGroup: View {
    @Environment(\.openSendReport) private var open
    @Environment(\.openSaySomething) private var saySomething
    @AppStorage(ShakePreference.key) private var shakeOn = ShakePreference.defaultValue
    #if DEBUG
    /// B.chat-motion (F129): DEBUG only, so the founder can compare the two send motions on his phone.
    @AppStorage(JournalSendMotion.debugKey) private var sendMotionB = false
    #endif

    var body: some View {
        RSettingsGroup {
            if let saySomething {
                RSettingsRow(
                    title: SaySomethingCopy.rowTitle, subline: SaySomethingCopy.rowSubline, symbol: "envelope",
                    trailing: .nav, action: saySomething
                )
                .accessibilityIdentifier("settings.saySomething")
            }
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
