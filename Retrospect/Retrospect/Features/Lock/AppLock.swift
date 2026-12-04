//
//  AppLock.swift
//  LOCK (founder, 2 Dec: "the app should still be locked but behind face id"): a signed-in person's app opens
//  behind Face ID, with the phone's passcode as the fallback (`.deviceOwnerAuthentication`). It locks on launch
//  and every time the app comes back from the background (F590: "I should see the face unlock every single time I
//  open the app"; `gracePeriod` is 0). The old app's setting (`faceIDEnabled`, on
//  by default) is the one switch for both apps.
//
//  This file is the decision alone, with no system calls, so it can be tested: `locks(at:...)` says whether a
//  moment locks, `Gate` carries what the cover needs between moments (locked, shielded, when the app left), and
//  `outcome(for:)` says what each answer from the phone does to the lock (LocalAuthentication is imported for
//  its error codes only). The debug launcher, the sample and demo flows, the design lab and a unit-test host
//  never lock (`isExempt`).
//
import Foundation
import LocalAuthentication

enum AppLock {
    /// The old app's key (RetrospectApp, DarkSettingsView, PrivacyAndSecurityView): one setting for both apps.
    static let settingKey = "faceIDEnabled"
    /// The old default: on.
    static let defaultEnabled = true
    /// F590 (founder, 3 Dec): "If I open and close the app, I should see the face unlock every single time I open
    /// the app." No grace: any return from the background asks again. Only the background counts; Control Center,
    /// a notification or the Face ID prompt itself (the app inactive, not backgrounded) never re-lock.
    static let gracePeriod: TimeInterval = 0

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
        /// The app is not in front (the app switcher, Control Center, the background) with the lock in force: a
        /// plain cover hides the app from the app switcher's picture. Not a lock, and it never looks like one:
        /// coming back always locks (F590: no grace period).
        private(set) var shielded = false
        /// The launch has not been decided yet (the session is still being read).
        private(set) var launchPending = true
        /// When the app went to the background, while it is there. On the continuous clock: it keeps counting
        /// while the phone sleeps and ignores Settings > Date & Time, so setting the time back can't skip the lock.
        /// (An instant only has to make sense inside one run of the app: a relaunch locks anyway.)
        private(set) var backgroundedAt: ContinuousClock.Instant?
        /// Counts each time the gate locks, so the cover asks once per lock (never again after a cancel).
        private(set) var locks = 0
        /// How long the app was in the background before its last return; nil until it has been away. The lock
        /// never reads it (F590: every return locks): it only sets how the page arrives after yes (F614).
        private(set) var lastAway: TimeInterval?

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

        /// The app stopped being in front without leaving yet: the app switcher is open over it (or Control
        /// Center, or a system alert). The shield goes up now, because the switcher's card is drawn from this
        /// moment on. While the lock page is up it already covers the app (and the Face ID prompt itself makes
        /// the app inactive), so a locked gate is left as it is. No time away is counted from here.
        mutating func inactive(enabled: Bool, signedIn: Bool, deviceSecured: Bool, exempt: Bool) {
            guard !locked else { return }
            shielded = AppLock.applies(enabled: enabled, signedIn: signedIn, deviceSecured: deviceSecured, exempt: exempt)
        }

        /// The app went to the background at `now`.
        mutating func background(at now: ContinuousClock.Instant, enabled: Bool, signedIn: Bool, deviceSecured: Bool, exempt: Bool) {
            backgroundedAt = now
            shielded = AppLock.applies(enabled: enabled, signedIn: signedIn, deviceSecured: deviceSecured, exempt: exempt)
        }

        /// The app is in front again at `now`: back from the background, it locks (F590: every time).
        mutating func active(at now: ContinuousClock.Instant, enabled: Bool, signedIn: Bool, deviceSecured: Bool, exempt: Bool) {
            shielded = false
            guard let since = backgroundedAt else { return }
            backgroundedAt = nil
            // the continuous clock never runs backwards; an earlier instant (only a caller's mistake) is no time away
            let away = max(0, since.duration(to: now) / .seconds(1))
            lastAway = away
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

    /// What an answer from the phone does to the lock.
    enum Outcome: Equatable {
        /// The lock lifts.
        case unlock
        /// The phone couldn't ask because the app wasn't in front yet: ask again when it is.
        case askWhenActive
        /// The person (or the system, or the app leaving) put the prompt away: the page waits with "try again".
        case rest
        /// Not passed: the page says so over "try again".
        case failed
    }

    /// What each LocalAuthentication error does. Only a phone whose passcode has been turned off lifts the lock
    /// (there is nothing left to ask with, as in the old app); every error this doesn't name stays locked.
    static func outcome(for code: LAError.Code) -> Outcome {
        switch code {
        case .passcodeNotSet: .unlock
        case .notInteractive: .askWhenActive
        case .userCancel, .systemCancel, .appCancel: .rest
        default: .failed
        }
    }

    /// How the phone will ask: the words on the lock page and the settings row follow it.
    enum Method: Equatable {
        case faceID, touchID, opticID, passcode

        /// Apple's own names, in Apple's capitals ("Face ID"), as the page and the settings row say them.
        var name: String {
            switch self {
            case .faceID: "Face ID"
            case .touchID: "Touch ID"
            case .opticID: "Optic ID"
            case .passcode: "your passcode"
            }
        }
    }

    /// The lock page's words. The page itself is the You map (F570) and shows none at rest: the title and the line
    /// are what VoiceOver reads.
    static let title = "retrospect is locked"
    static func line(_ method: Method) -> String {
        "use \(method.name) to open your journal."
    }

    /// What VoiceOver says the page is doing, in the phone's own words for it.
    static func spokenStatus(_ method: Method) -> String {
        switch method {
        case .passcode: "Enter your passcode"
        case .faceID, .touchID, .opticID: "Opening with \(method.name)"
        }
    }

    /// After a miss: the one lit button, and the quieter way in under it.
    static let retry = "try again"
    static let usePasscode = "use passcode"
    /// The line over the button when the phone said no. Not shown when the person put the prompt away themselves.
    static func missedLine(_ method: Method) -> String {
        switch method {
        case .passcode: "that didn't open it this time."
        case .faceID, .touchID, .opticID: "\(method.name) didn't open it this time."
        }
    }

    /// Yes has come and the map is on its way through. If the map never says it has gone (its window lost its
    /// screen), the page goes after this long anyway: an unlocked app is never left under a picture of a lock.
    static let openingLimit: TimeInterval = 2 // literal-ok: F570 seconds; the map is gone 0.61 s after yes

    /// The reason the system prompt shows under "Face ID" (and on the passcode page).
    static let reason = "unlock retrospect to see your journal"

    /// The settings row's words, following how this phone asks ("lock with Touch ID" on a Touch ID phone).
    static func settingTitle(_ method: Method) -> String {
        "lock with \(method.name)"
    }

    /// Under the row: what the lock does, or, on a phone with no passcode, why the switch does nothing.
    static func settingSubline(_ method: Method, deviceSecured: Bool) -> String {
        guard deviceSecured else { return "set a passcode on this phone to use the lock" }
        return switch method {
        case .passcode: "asks for your passcode when you open retrospect"
        case .faceID, .touchID, .opticID: "asks for \(method.name), or your passcode, when you open retrospect"
        }
    }

    /// Turning the lock off is asked for like an unlock, so a person holding the open app can't remove it quietly.
    /// Turning it on needs nothing, and a phone with no passcode has nothing to ask with (the lock isn't in force).
    static func asksBeforeSetting(_ on: Bool, deviceSecured: Bool) -> Bool {
        !on && deviceSecured
    }

    /// The reason the system prompt shows when the lock is being turned off.
    static let turnOffReason = "turn off the lock on retrospect"
}
