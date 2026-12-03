//
//  AppLockTests.swift
//  LOCK (2 Dec): when the new root locks behind Face ID. The decision and the gate are pure, so every rule is
//  checked here without LocalAuthentication.
//
import Foundation
import LocalAuthentication
@testable import Retrospect
import Testing

struct AppLockTests {
    /// The gate reads time away from the continuous clock, which Settings > Date & Time can't move.
    private static let start = ContinuousClock.now

    @Test("a signed-in launch locks; signed out, setting off, no passcode or an exempt host does not")
    func launch() {
        #expect(AppLock.locks(at: .launch, enabled: true, signedIn: true, deviceSecured: true, exempt: false))
        #expect(!AppLock.locks(at: .launch, enabled: true, signedIn: false, deviceSecured: true, exempt: false))
        #expect(!AppLock.locks(at: .launch, enabled: false, signedIn: true, deviceSecured: true, exempt: false))
        #expect(!AppLock.locks(at: .launch, enabled: true, signedIn: true, deviceSecured: false, exempt: false))
        #expect(!AppLock.locks(at: .launch, enabled: true, signedIn: true, deviceSecured: true, exempt: true))
    }

    @Test("coming back locks only after the grace period")
    func returning() {
        let grace = AppLock.gracePeriod
        #expect(grace > 0 && grace <= 60, "a short grace period")
        func locks(_ away: TimeInterval) -> Bool {
            AppLock.locks(at: .returned(away: away), enabled: true, signedIn: true, deviceSecured: true, exempt: false)
        }
        #expect(!locks(0))
        #expect(!locks(grace - 1))
        #expect(locks(grace))
        #expect(locks(60 * 60))
        #expect(!AppLock.locks(at: .returned(away: 60 * 60), enabled: false, signedIn: true, deviceSecured: true, exempt: false))
    }

    @Test("the old setting is reused: same key, on by default")
    func setting() {
        #expect(AppLock.settingKey == "faceIDEnabled")
        #expect(AppLock.defaultEnabled)
    }

    @Test("the launcher, the sample and demo flows, the design lab and a unit-test host are exempt; the app is not")
    func exempt() {
        let none: [String: String] = [:]
        #expect(AppLock.isExempt(arguments: ["app", "-Screen", "JR-1", "-State", "full"], environment: none, debug: true))
        #expect(AppLock.isExempt(arguments: ["app", "-Flow", "sample"], environment: none, debug: true))
        #expect(AppLock.isExempt(arguments: ["app", "-Flow", "demo"], environment: none, debug: true))
        #expect(AppLock.isExempt(arguments: ["app", "-DesignLab"], environment: none, debug: true))
        #expect(AppLock.isExempt(arguments: ["app"], environment: ["XCTestConfigurationFilePath": "/x"], debug: false))
        #expect(!AppLock.isExempt(arguments: ["app"], environment: none, debug: true))
        #expect(!AppLock.isExempt(arguments: ["app", "-TestSignIn"], environment: none, debug: true))
        // a release build has no launcher: its arguments never unlock it
        #expect(!AppLock.isExempt(arguments: ["app", "-Screen", "JR-1"], environment: none, debug: false))
    }

    @Test("only a read session counts: nil and a locked Keychain wait")
    func signedIn() {
        #expect(AppLock.signedIn(nil) == nil)
        #expect(AppLock.signedIn(.locked) == nil)
        #expect(AppLock.signedIn(.signedOut(hasSignedInBefore: true, reason: .none)) == false)
        #expect(AppLock.signedIn(.signedIn(userID: "u", access: .member)) == true)
    }

    @Test("the gate locks at launch once the session is read, and asks once")
    func gateLaunch() {
        var gate = AppLock.Gate()
        gate.session(signedIn: nil, enabled: true, deviceSecured: true, exempt: false)
        #expect(!gate.covered && gate.launchPending)
        gate.session(signedIn: true, enabled: true, deviceSecured: true, exempt: false)
        #expect(gate.locked && gate.covered && gate.locks == 1)
        // the same answer again changes nothing and asks nothing more
        gate.session(signedIn: true, enabled: true, deviceSecured: true, exempt: false)
        #expect(gate.locks == 1)
        gate.unlocked()
        #expect(!gate.covered)
    }

    @Test("signing in after a signed-out launch does not lock; signing out lifts the lock")
    func gateSignIn() {
        var gate = AppLock.Gate()
        gate.session(signedIn: false, enabled: true, deviceSecured: true, exempt: false)
        gate.session(signedIn: true, enabled: true, deviceSecured: true, exempt: false)
        #expect(!gate.locked)

        var locked = AppLock.Gate()
        locked.session(signedIn: true, enabled: true, deviceSecured: true, exempt: false)
        locked.session(signedIn: false, enabled: true, deviceSecured: true, exempt: false)
        #expect(!locked.covered)
    }

    @Test("the background shields the app; back inside the grace period it lifts, after it the app locks")
    func gateReturn() {
        var gate = AppLock.Gate()
        gate.session(signedIn: true, enabled: false, deviceSecured: true, exempt: false)
        gate.session(signedIn: true, enabled: true, deviceSecured: true, exempt: false)
        #expect(!gate.locked, "the launch was decided with the setting off")

        gate.background(at: Self.start, enabled: true, signedIn: true, deviceSecured: true, exempt: false)
        #expect(gate.shielded && gate.covered && !gate.locked, "the app switcher's picture is the plain cover, not the journal")
        gate.active(at: Self.start.advanced(by: .seconds(5)), enabled: true, signedIn: true, deviceSecured: true, exempt: false)
        #expect(!gate.covered)

        gate.background(at: Self.start, enabled: true, signedIn: true, deviceSecured: true, exempt: false)
        gate.active(at: Self.start.advanced(by: .seconds(AppLock.gracePeriod + 1)), enabled: true, signedIn: true, deviceSecured: true, exempt: false)
        #expect(gate.locked && !gate.shielded && gate.locks == 1)
    }

    @Test("a lock still up when the app left asks again on return, even inside the grace period")
    func gateStillLocked() {
        var gate = AppLock.Gate()
        gate.session(signedIn: true, enabled: true, deviceSecured: true, exempt: false)
        gate.background(at: Self.start, enabled: true, signedIn: true, deviceSecured: true, exempt: false)
        gate.active(at: Self.start.advanced(by: .seconds(1)), enabled: true, signedIn: true, deviceSecured: true, exempt: false)
        #expect(gate.locked && gate.locks == 2)
    }

    @Test("the app switcher opening shields the app at once, counts no time away, and never locks by itself")
    func gateInactive() {
        var gate = AppLock.Gate()
        gate.session(signedIn: false, enabled: true, deviceSecured: true, exempt: false)
        gate.inactive(enabled: true, signedIn: true, deviceSecured: true, exempt: false)
        #expect(gate.shielded && gate.covered && !gate.locked)
        #expect(gate.backgroundedAt == nil, "only the background starts the time away")
        // back from the switcher (or Control Center) without leaving: the shield lifts and nothing is asked
        gate.active(at: Self.start.advanced(by: .seconds(3600)), enabled: true, signedIn: true, deviceSecured: true, exempt: false)
        #expect(!gate.covered && gate.locks == 0)

        // setting off, signed out, no passcode or an exempt host: nothing to shield
        gate.inactive(enabled: false, signedIn: true, deviceSecured: true, exempt: false)
        #expect(!gate.covered)
        gate.inactive(enabled: true, signedIn: false, deviceSecured: true, exempt: false)
        #expect(!gate.covered)
        gate.inactive(enabled: true, signedIn: true, deviceSecured: false, exempt: false)
        #expect(!gate.covered)
        gate.inactive(enabled: true, signedIn: true, deviceSecured: true, exempt: true)
        #expect(!gate.covered)
    }

    @Test("the Face ID prompt makes the app inactive: a locked gate stays the lock, with no shield left behind it")
    func gateInactiveWhileLocked() {
        var gate = AppLock.Gate()
        gate.session(signedIn: true, enabled: true, deviceSecured: true, exempt: false)
        gate.inactive(enabled: true, signedIn: true, deviceSecured: true, exempt: false)
        #expect(gate.locked && !gate.shielded)
        gate.unlocked()
        #expect(!gate.covered, "Face ID passed before the app is active again: the app shows at once")
    }

    @Test("an active moment with no background before it changes nothing; an exempt host is never covered")
    func gateEdges() {
        var gate = AppLock.Gate()
        gate.session(signedIn: false, enabled: true, deviceSecured: true, exempt: false)
        // active with no background before it (the Face ID prompt, Control Center) changes nothing
        gate.active(at: Self.start, enabled: true, signedIn: true, deviceSecured: true, exempt: false)
        #expect(!gate.covered)
        // the continuous clock can't run backwards; an earlier instant is read as no time away, not a crash or a lock
        gate.background(at: Self.start, enabled: true, signedIn: true, deviceSecured: true, exempt: false)
        gate.active(at: Self.start.advanced(by: .seconds(-3600)), enabled: true, signedIn: true, deviceSecured: true, exempt: false)
        #expect(!gate.locked)

        var exempt = AppLock.Gate()
        exempt.session(signedIn: true, enabled: true, deviceSecured: true, exempt: true)
        exempt.background(at: Self.start, enabled: true, signedIn: true, deviceSecured: true, exempt: true)
        #expect(!exempt.covered)
        exempt.active(at: Self.start.advanced(by: .seconds(3600)), enabled: true, signedIn: true, deviceSecured: true, exempt: true)
        #expect(!exempt.covered)
    }

    @Test("only a phone with no passcode left lifts the lock; every other answer from the phone stays locked")
    func outcomes() {
        #expect(AppLock.outcome(for: .passcodeNotSet) == .unlock)
        #expect(AppLock.outcome(for: .notInteractive) == .askWhenActive)
        #expect(AppLock.outcome(for: .userCancel) == .rest)
        #expect(AppLock.outcome(for: .systemCancel) == .rest)
        #expect(AppLock.outcome(for: .appCancel) == .rest)
        let staysLocked: [LAError.Code] = [
            .authenticationFailed, .biometryLockout, .biometryNotAvailable, .biometryNotEnrolled, .invalidContext, .userFallback,
        ]
        for code in staysLocked {
            #expect(AppLock.outcome(for: code) == .failed, "\(code.rawValue) must not unlock")
        }
    }

    @Test("the page and the settings row name how the phone will ask, in Apple's capitals")
    func words() {
        #expect(AppLock.line(.faceID) == "use Face ID to open your journal.")
        #expect(AppLock.line(.touchID) == "use Touch ID to open your journal.")
        #expect(AppLock.line(.passcode) == "use your passcode to open your journal.")
        #expect(AppLock.settingTitle(.faceID) == "lock with Face ID")
        #expect(AppLock.settingTitle(.touchID) == "lock with Touch ID")
        #expect(AppLock.settingTitle(.passcode) == "lock with your passcode")
        #expect(AppLock.settingSubline(.faceID, deviceSecured: true) == "asks for Face ID, or your passcode, when you open retrospect")
        #expect(AppLock.settingSubline(.passcode, deviceSecured: true) == "asks for your passcode when you open retrospect")
        #expect(AppLock.settingSubline(.faceID, deviceSecured: false) == "set a passcode on this phone to use the lock")
    }

    @Test("turning the lock off is asked for like an unlock; turning it on, or a phone with no passcode, is not")
    func turningOff() {
        #expect(AppLock.asksBeforeSetting(false, deviceSecured: true))
        #expect(!AppLock.asksBeforeSetting(true, deviceSecured: true))
        #expect(!AppLock.asksBeforeSetting(false, deviceSecured: false))
    }
}
