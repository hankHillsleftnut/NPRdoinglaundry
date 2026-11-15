//
//  CaptureIntents.swift
//  L-live LA0 (change 53, F163): the ways into a recording, shared by the app and the widget
//  extension (an intent a Control or a Live Activity button runs must be in both targets).
//  The system runs these in the app's process (audio recording and Live Activity intents always
//  do), where the app has set `CaptureBridge`; inside the extension the bridge is empty and the
//  intent says so instead of pretending.
//
//  LA0 tests three routes on the founder's phone, locked and unlocked (spec §6, D1):
//  - A `StartCaptureIntent`: `AudioRecordingIntent`, background only. The one we want.
//  - B `StartCaptureDynamicIntent`: background first; iOS 26 moves it to the foreground only if
//    the mic refuses to start in the background.
//  - C `OpenCaptureIntent`: opens the app straight into recording (the fallback, D1-a).
//
import AppIntents
import Foundation

/// Which way a recording was started. Kept in the attempt log and on the activity; never shown.
enum CaptureRoute: String, Codable, Sendable, CaseIterable {
    case background, dynamic, dynamicForeground, app, control, inApp
}

enum CaptureStartError: Error, Equatable {
    /// Running where nothing can record (the widget extension's process).
    case noRecorder
    /// The person has not allowed the mic (or speech) yet.
    case micNotAllowed
    /// The audio session or the recorder refused to start.
    case micUnavailable(String)
}

/// F272: which route a press takes. `auto` is A, then B, then C; the LA0 build has a DEBUG switch
/// in settings that forces one, so the locked-phone case can be confirmed route by route.
enum CaptureRouteChoice: String, CaseIterable, Sendable {
    case auto, a, b, c

    static let key = "capture.forceRoute"

    /// The switch's value; the app sets the reader (the widget extension reads no settings, so it links no
    /// UserDefaults and its privacy manifest stays empty).
    @MainActor static var read: () -> CaptureRouteChoice = { .auto }

    @MainActor static var current: CaptureRouteChoice {
        read()
    }
}

/// The app's capture, reached from an intent. Set once at launch by the app; nil in the extension.
@MainActor
enum CaptureBridge {
    static var begin: ((CaptureRoute) async throws -> Void)?
    static var finish: (() async -> Void)?

    static func start(_ route: CaptureRoute) async throws {
        guard let begin else { throw CaptureStartError.noRecorder }
        try await begin(route)
    }

    /// Why the last press fell back (logged by the app with the attempt).
    static var fallbackReason: String?

    /// F272, one press: A records in the background and never opens the app. Only if A fails, B
    /// brings the app forward (iOS 26) and records there; only if that fails too, C records in the
    /// app (route `.app`), with the reasons logged. A forced choice stops at its own route.
    static func pressed(_ route: CaptureRoute, continueInForeground: () async throws -> Void) async throws {
        let choice = CaptureRouteChoice.current
        var reasons: [String] = []
        if choice == .auto || choice == .a {
            do {
                return try await start(route)
            } catch CaptureStartError.noRecorder {
                throw CaptureStartError.noRecorder
            } catch {
                reasons.append("A: \(error)")
                if choice == .a {
                    throw error
                }
            }
        }
        fallbackReason = reasons.joined(separator: "; ")
        try await continueInForeground()
        if choice == .auto || choice == .b {
            do {
                return try await start(.dynamicForeground)
            } catch {
                reasons.append("B: \(error)")
                if choice == .b {
                    throw error
                }
            }
        }
        fallbackReason = reasons.joined(separator: "; ")
        try await start(.app)
    }
}

/// A, the default (F272): the Action button shortcut and the Control. Records in the background with
/// the Live Activity and never opens the app; falls back to B, then C, only when A can't record.
struct StartCaptureIntent: AudioRecordingIntent {
    static let title: LocalizedStringResource = "Record a thought"
    static let description: IntentDescription? = IntentDescription("Takes a thought down for Retro without opening the app.")

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes {
        [.background, .foreground(.dynamic)]
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        try await CaptureBridge.pressed(.background) { try await captureForeground(self) }
        return .result()
    }
}

/// Brings the app forward for routes B and C (iOS 26); before iOS 26 there is no fallback.
@MainActor
func captureForeground(_ intent: some AppIntent) async throws {
    guard #available(iOS 26.0, *) else { throw CaptureStartError.micUnavailable("no foreground fallback before iOS 26") }
    try await intent.continueInForeground(nil, alwaysConfirm: false)
}

/// B: background first, the app only if the mic won't start there (iOS 26).
struct StartCaptureDynamicIntent: AudioRecordingIntent {
    static let title: LocalizedStringResource = "Record a thought, open if needed"
    static let description: IntentDescription? = IntentDescription("Takes a thought down; opens Retrospect only if the mic needs it.")

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes {
        [.background, .foreground(.dynamic)]
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        do {
            try await CaptureBridge.start(.dynamic)
        } catch CaptureStartError.noRecorder {
            throw CaptureStartError.noRecorder
        } catch {
            CaptureBridge.fallbackReason = "B: \(error)"
            try await captureForeground(self)
            try await CaptureBridge.start(.dynamicForeground)
        }
        return .result()
    }
}

/// C: open the app straight into recording, one press (the fallback).
struct OpenCaptureIntent: AppIntent {
    static let title: LocalizedStringResource = "Record a thought in the app"
    static let description: IntentDescription? = IntentDescription("Opens Retrospect already recording.")
    static let openAppWhenRun = true

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes {
        .foreground(.immediate)
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        try await CaptureBridge.start(.app)
        return .result()
    }
}

/// The Control (lock screen, Control Center, Action button; F271). Same chain as A (F272), logged as its own route.
struct ControlCaptureIntent: AudioRecordingIntent {
    static let title: LocalizedStringResource = "Record a thought"
    static let description: IntentDescription? = IntentDescription("Takes a thought down for Retro.")
    static let isDiscoverable = false

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes {
        [.background, .foreground(.dynamic)]
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        try await CaptureBridge.pressed(.control) { try await captureForeground(self) }
        return .result()
    }
}

/// The slip's stop button: ends the recording and hands it to Retro, without opening the app.
struct StopCaptureIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop recording"
    static let isDiscoverable = false

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        await CaptureBridge.finish?()
        return .result()
    }
}

/// The session ticket's play and pause, run in the app's process (it owns the player).
@MainActor
enum SessionBridge {
    static var toggle: ((String) async -> Void)?
}

struct SessionPlayPauseIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play or pause the session"
    static let isDiscoverable = false

    @Parameter(title: "Episode")
    var episodeID: String

    init() {}

    init(episodeID: String) {
        self.episodeID = episodeID
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        await SessionBridge.toggle?(episodeID)
        return .result()
    }
}
