//
//  AppLockTests.swift
//  LOCK (2 Dec): when the new root locks behind Face ID. The decision and the gate are pure, so every rule is
//  checked here without LocalAuthentication.
//
import Foundation
@testable import Retrospect
import Testing

struct AppLockTests {
    private static let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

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
        #expect(gate.shielded && gate.covered && !gate.locked, "the app switcher's picture is the lock page")
        gate.active(at: Self.start.addingTimeInterval(5), enabled: true, signedIn: true, deviceSecured: true, exempt: false)
        #expect(!gate.covered)

        gate.background(at: Self.start, enabled: true, signedIn: true, deviceSecured: true, exempt: false)
        gate.active(at: Self.start.addingTimeInterval(AppLock.gracePeriod + 1), enabled: true, signedIn: true, deviceSecured: true, exempt: false)
        #expect(gate.locked && !gate.shielded && gate.locks == 1)
    }

    @Test("a lock still up when the app left asks again on return, even inside the grace period")
    func gateStillLocked() {
        var gate = AppLock.Gate()
        gate.session(signedIn: true, enabled: true, deviceSecured: true, exempt: false)
        gate.background(at: Self.start, enabled: true, signedIn: true, deviceSecured: true, exempt: false)
        gate.active(at: Self.start.addingTimeInterval(1), enabled: true, signedIn: true, deviceSecured: true, exempt: false)
        #expect(gate.locked && gate.locks == 2)
    }

    @Test("inactive moments and a clock set back never lock; an exempt host is never covered")
    func gateEdges() {
        var gate = AppLock.Gate()
        gate.session(signedIn: false, enabled: true, deviceSecured: true, exempt: false)
        // active with no background before it (the Face ID prompt, Control Center) changes nothing
        gate.active(at: Self.start, enabled: true, signedIn: true, deviceSecured: true, exempt: false)
        #expect(!gate.covered)
        gate.background(at: Self.start, enabled: true, signedIn: true, deviceSecured: true, exempt: false)
        gate.active(at: Self.start.addingTimeInterval(-3600), enabled: true, signedIn: true, deviceSecured: true, exempt: false)
        #expect(!gate.locked)

        var exempt = AppLock.Gate()
        exempt.session(signedIn: true, enabled: true, deviceSecured: true, exempt: true)
        exempt.background(at: Self.start, enabled: true, signedIn: true, deviceSecured: true, exempt: true)
        #expect(!exempt.covered)
        exempt.active(at: Self.start.addingTimeInterval(3600), enabled: true, signedIn: true, deviceSecured: true, exempt: true)
        #expect(!exempt.covered)
    }

    @Test("the page names how the phone will ask")
    func words() {
        #expect(AppLock.line(.faceID) == "use face id to open your journal.")
        #expect(AppLock.line(.passcode) == "use your passcode to open your journal.")
    }
}
