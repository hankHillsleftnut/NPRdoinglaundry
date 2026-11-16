//
//  RetrospectWidgetsControl.swift
//  L-live LA0 (F163, F271): the record Control. iOS 18+ lists it in the lock screen's control
//  picker (in place of the flashlight or the camera), in Control Center and on the Action button.
//  It runs the recording intent itself: in the background when the mic is allowed, and it opens the
//  app only when it must (`ControlCaptureIntent`: background, then foreground if the mic refuses).
//  Symbol: SF Symbols' `mic.fill`, the closest to the app's ink mic (a Control needs an SF Symbol,
//  and no custom symbol export of the ink mic exists yet).
//

import AppIntents
import SwiftUI
import WidgetKit

struct RetrospectWidgetsControl: ControlWidget {
    static let kind = "com.shauryanarang.Retrospect.startVoiceNote"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: ControlCaptureIntent()) {
                Label("record a thought", systemImage: "mic.fill")
            }
        }
        .displayName("record a thought")
        .description("Takes a thought down for Retro, without opening the app.")
    }
}
