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
//  16 Nov crash (iOS 27.3, Action button, app not open): iOS ends the app when an
//  `AudioRecordingIntent` returns with the mic on and no Live Activity ("AudioRecordingIntent was
//  performed with an active audio session but without a Live Activity"). Two rules follow:
//  - the recording intents are also `LiveActivityIntent`s, which is what lets an app that is not
//    on screen start a Live Activity at all (without it: "Target is not foreground");
//  - an intent never turns the mic on without the slip (`CaptureStartError.noLiveActivity`). The
//    press then moves to the app, and if the slip can't start there either (Live Activities off),
//    the app records after the intent has returned (`CaptureBridge.startInApp`).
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
    /// The Live Activity didn't start, so the mic was left off: iOS ends the app if a recording
    /// intent returns with the mic on and no Live Activity.
    case noLiveActivity(String)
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

    /// Starts a recording once the running intent has returned, slip or no slip. Set by the app.
    static var beginAfterIntent: ((CaptureRoute) -> Void)?

    /// An intent is bringing the app to the front to record (the shortcut, the Action button, the Control's
    /// fallback). Set by the app: the Face ID lock lets the person in quickly (F614). Nil in the extension.
    static var broughtForward: (() -> Void)?

    static func start(_ route: CaptureRoute) async throws {
        guard let begin else { throw CaptureStartError.noRecorder }
        try await begin(route)
    }

    /// A start with the app in front. If even here no Live Activity starts (they are switched off),
    /// the app records by itself once the intent has returned: no intent returns with the mic on and no slip.
    static func startInApp(_ route: CaptureRoute) async throws {
        broughtForward?()
        do {
            try await start(route)
        } catch CaptureStartError.noLiveActivity {
            guard let beginAfterIntent else { throw CaptureStartError.noRecorder }
            beginAfterIntent(.app)
        }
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
        broughtForward?()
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
        try await startInApp(.app)
    }
}

/// A, the default (F272): the Action button shortcut and the Control. Records in the background with
/// the Live Activity and never opens the app; falls back to B, then C, only when A can't record.
/// `LiveActivityIntent` is what allows the Live Activity to start while the app is not on screen.
struct StartCaptureIntent: AudioRecordingIntent, LiveActivityIntent {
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
struct StartCaptureDynamicIntent: AudioRecordingIntent, LiveActivityIntent {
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
            try await CaptureBridge.startInApp(.dynamicForeground)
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
        try await CaptureBridge.startInApp(.app)
        return .result()
    }
}

/// The Control (lock screen, Control Center, Action button; F271). Same chain as A (F272), logged as its own route.
struct ControlCaptureIntent: AudioRecordingIntent, LiveActivityIntent {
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
