//
//  AppLock.swift
//  LOCK (founder, 2 Dec: "the app should still be locked but behind face id"): a signed-in person's app opens
//  behind Face ID, with the phone's passcode as the fallback (`.deviceOwnerAuthentication`). It locks on launch
//  and when the app comes back after more than `gracePeriod` away. The old app's setting (`faceIDEnabled`, on
//  by default) is the one switch for both apps.
//
//  This file is the decision alone, with no system calls, so it can be tested: `locks(at:...)` says whether a
//  moment locks, and `Gate` carries what the cover needs between moments (locked, shielded, when the app left).
//  The debug launcher, the sample and demo flows, the design lab and a unit-test host never lock (`isExempt`).
//
import Foundation

enum AppLock {
    /// The old app's key (RetrospectApp, DarkSettingsView, PrivacyAndSecurityView): one setting for both apps.
    static let settingKey = "faceIDEnabled"
    /// The old default: on.
    static let defaultEnabled = true
    /// Away for less than this (a quick look at another app) comes back without asking again.
    static let gracePeriod: TimeInterval = 30

    /// When the lock is asked.
    enum Moment: Equatable {
        /// The app has just started and the session has been read.
        case launch
        /// The app came back to the front after `away` seconds in the background.
        case returned(away: TimeInterval)
    }

    /// Whether this moment locks the app. Only a signed-in person with the setting on, on a phone that has a
    /// passcode (without one there is nothing to unlock with, as in the old app), and never a debug or test host.
    static func locks(at moment: Moment, enabled: Bool, signedIn: Bool, deviceSecured: Bool, exempt: Bool) -> Bool {
        guard applies(enabled: enabled, signedIn: signedIn, deviceSecured: deviceSecured, exempt: exempt) else { return false }
        switch moment {
        case .launch:
            return true
        case let .returned(away):
            return away >= gracePeriod
        }
    }

    /// The lock is in force at all (whatever the moment).
    static func applies(enabled: Bool, signedIn: Bool, deviceSecured: Bool, exempt: Bool) -> Bool {
        enabled && signedIn && deviceSecured && !exempt
    }

    /// A signed-in session, any access (a paused person's page is theirs too). Nil (not read yet) and `.locked`
    /// (the Keychain can't be read yet) are not answers: the caller waits for one.
    static func signedIn(_ state: Session.State?) -> Bool? {
        switch state {
        case nil, .locked?: nil
        case .signedIn?: true
        case .signedOut?: false
        }
    }

    /// Launches that are not the person's app: the screen launcher (`-Screen`), the sample and demo flows (`-Flow`),
    /// the design lab (`-DesignLab`), all debug only, and a unit-test host in any build.
    static func isExempt(arguments: [String], environment: [String: String], debug: Bool) -> Bool {
        if environment["XCTestConfigurationFilePath"] != nil {
            return true
        }
        guard debug else { return false }
        return arguments.contains { ["-Screen", "-Flow", "-DesignLab"].contains($0) }
    }

    /// What the cover holds between moments. Pure: the cover feeds it the session, the scene and the clock.
    struct Gate: Equatable {
        /// Face ID (or the passcode) must be passed before the app shows.
        private(set) var locked = false
        /// The app is in the background with the lock in force: the cover hides the app from the app switcher's
        /// picture. Not a lock: coming back inside the grace period lifts it without asking.
        private(set) var shielded = false
        /// The launch has not been decided yet (the session is still being read).
        private(set) var launchPending = true
        /// When the app went to the background, while it is there.
        private(set) var backgroundedAt: Date?
        /// Counts each time the gate locks, so the cover asks once per lock (never again after a cancel).
        private(set) var locks = 0

        /// The cover shows.
        var covered: Bool {
            locked || shielded
        }

        /// The session's state changed. The first answer decides the launch; a sign-in after it never locks (the
        /// person has just proved who they are), and signing out lifts everything (the sign-in page shows).
        mutating func session(signedIn: Bool?, enabled: Bool, deviceSecured: Bool, exempt: Bool) {
            guard let signedIn else { return }
            if launchPending {
                launchPending = false
                lock(if: AppLock.locks(at: .launch, enabled: enabled, signedIn: signedIn, deviceSecured: deviceSecured, exempt: exempt))
            } else if !signedIn {
                locked = false
                shielded = false
            }
        }

        /// The app went to the background at `now`.
        mutating func background(at now: Date, enabled: Bool, signedIn: Bool, deviceSecured: Bool, exempt: Bool) {
            backgroundedAt = now
            shielded = AppLock.applies(enabled: enabled, signedIn: signedIn, deviceSecured: deviceSecured, exempt: exempt)
        }

        /// The app is in front again at `now`: it locks if it was away for the grace period or longer.
        mutating func active(at now: Date, enabled: Bool, signedIn: Bool, deviceSecured: Bool, exempt: Bool) {
            shielded = false
            guard let since = backgroundedAt else { return }
            backgroundedAt = nil
            // a clock set back reads as no time away
            let away = max(0, now.timeIntervalSince(since))
            let due = AppLock.locks(at: .returned(away: away), enabled: enabled, signedIn: signedIn, deviceSecured: deviceSecured, exempt: exempt)
            // still locked from before (the prompt was cancelled when the app left): ask again, once, on return
            if due || locked {
                locked = true
                locks += 1
            }
        }

        /// Face ID or the passcode passed, or the phone has nothing left to ask with.
        mutating func unlocked() {
            locked = false
        }

        private mutating func lock(if shouldLock: Bool) {
            guard shouldLock, !locked else { return }
            locked = true
            locks += 1
        }
    }

    /// How the phone will ask: the words on the lock page follow it.
    enum Method: Equatable {
        case faceID, touchID, opticID, passcode

        /// "face id", as the page and the settings row say it.
        var name: String {
            switch self {
            case .faceID: "face id"
            case .touchID: "touch id"
            case .opticID: "optic id"
            case .passcode: "your passcode"
            }
        }
    }

    /// The lock page's words.
    static let title = "retrospect is locked"
    static func line(_ method: Method) -> String {
        "use \(method.name) to open your journal."
    }

    static let button = "unlock"
    static let failedLine = "that didn't unlock it. try again."
    /// The reason the system prompt shows under "Face ID" (and on the passcode page).
    static let reason = "unlock retrospect to see your journal"
    static let settingTitle = "lock with face id"
    static let settingSubline = "asks for face id, or your passcode, when you open retrospect"
}
