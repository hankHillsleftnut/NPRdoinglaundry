//
//  CaptureShortcuts.swift
//  L-live LA0 (F163): the App Shortcuts that show up in Shortcuts, Siri and the Action button's
//  list the moment the app is installed. Three ways to start a recording, so the phone test can
//  compare them (StartCaptureIntent, StartCaptureDynamicIntent, OpenCaptureIntent: see
//  LiveActivities/CaptureIntents.swift). Replaces the old "Start Voice Recording" shortcut, which
//  set a flag only the old screens read.
//
import AppIntents

struct RetrospectShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartCaptureIntent(),
            phrases: [
                "Record a thought in \(.applicationName)",
                "Take a note in \(.applicationName)",
                "Start recording in \(.applicationName)",
            ],
            shortTitle: "Record a thought",
            systemImageName: "waveform"
        )
        AppShortcut(
            intent: StartCaptureDynamicIntent(),
            phrases: ["Record a thought with \(.applicationName), open if needed"],
            shortTitle: "Record, open if needed",
            systemImageName: "waveform.badge.plus"
        )
        AppShortcut(
            intent: OpenCaptureIntent(),
            phrases: ["Open \(.applicationName) and record"],
            shortTitle: "Record in the app",
            systemImageName: "mic"
        )
    }

    static var shortcutTileColor: ShortcutTileColor {
        .lightBlue
    }
}
