@testable import Retrospect
import Testing

/// Contract 01 §3: which page each (session, access, pending code, seen) row lands on.
struct FirstRunRouteTests {
    private func route(
        _ session: Session.State, code: Bool = false, seen: Bool = false, flags: Store.PersonFlags.FirstRun? = nil, door: FirstRunRoute.Door? = nil
    ) -> FirstRunRoute {
        FirstRunRoute.route(session: session, hasPendingCode: code, youreInSeen: seen, firstRun: flags, door: door)
    }

    private func signedIn(_ access: Session.AccessState) -> Session.State {
        .signedIn(userID: "u", access: access)
    }

    @Test("signed out (change 39): a new phone lands on the invite gate; a phone that signed in before keeps welcome back; a waiting code is the gate")
    func signedOut() {
        let new = Session.State.signedOut(hasSignedInBefore: false, reason: .none)
        let returning = Session.State.signedOut(hasSignedInBefore: true, reason: .revoked)
        #expect(route(new) == .inviteGate, "the code screen is the first thing a brand-new person sees")
        #expect(route(new, code: true) == .inviteGate)
        #expect(route(returning) == .signIn(returning: true))
        #expect(route(returning, code: true) == .inviteGate, "a waiting code is the gate, as before")
    }

    @Test("second review, finding 3: a code kept by 'sign in to check it' keeps the gate, whatever door was taken before")
    func keptCodeKeepsTheGate() {
        let new = Session.State.signedOut(hasSignedInBefore: false, reason: .none)
        #expect(route(new, code: true, door: .member) == .inviteGate, "never welcome back for a new person with a kept code")
        #expect(route(new, code: true, door: .waitlist) == .inviteGate)
    }

    @Test("signed out with no code, the gate's two doors open sign-in: 'already a member' is welcome back (F178), the waitlist is the first-time page")
    func doors() {
        let new = Session.State.signedOut(hasSignedInBefore: false, reason: .none)
        #expect(route(new, door: .member) == .signIn(returning: true))
        #expect(route(new, door: .waitlist) == .signIn(returning: false))
        #expect(route(new, code: true, door: .member) == .inviteGate, "a code that arrives wins over a door")
        #expect(route(new, code: true, door: .waitlist) == .inviteGate)
        #expect(
            route(.signedOut(hasSignedInBefore: true, reason: .none), door: .waitlist) == .signIn(returning: true),
            "this phone's welcome back is unchanged"
        )
    }

    private static let everyFlags: [Store.PersonFlags.FirstRun?] = [
        nil, Flags(started: false, done: false), Flags(started: true, done: false), Flags(started: true, done: true),
    ]
    private static let everyDoor: [FirstRunRoute.Door?] = [nil, .member, .waitlist]

    @Test("signed out, nothing reaches the journal, the first run or you're in: only the gate or sign-in, whatever else is true")
    func signedOutNeverInside() {
        for before in [false, true] {
            for reason in [Session.SignedOutReason.none, .signedOut, .revoked] {
                let state = Session.State.signedOut(hasSignedInBefore: before, reason: reason)
                for code in [false, true] {
                    for seen in [false, true] {
                        for flags in Self.everyFlags {
                            for door in Self.everyDoor {
                                let landed = route(state, code: code, seen: seen, flags: flags, door: door)
                                let allowed: [FirstRunRoute] = [.inviteGate, .signIn(returning: false), .signIn(returning: true)]
                                #expect(allowed.contains(landed), "\(state) code \(code) door \(String(describing: door)) → \(landed)")
                            }
                        }
                    }
                }
            }
        }
    }

    @Test("signed in, the door changes nothing: every row lands where it did")
    func signedInUnchanged() {
        for access in [Session.AccessState.waitlisted, .approved, .member, .staff, .suspended, .unknown] {
            for code in [false, true] {
                for seen in [false, true] {
                    for flags in Self.everyFlags {
                        let before = route(signedIn(access), code: code, seen: seen, flags: flags)
                        for door in Self.everyDoor {
                            #expect(route(signedIn(access), code: code, seen: seen, flags: flags, door: door) == before)
                        }
                    }
                }
            }
        }
        #expect(route(.locked, door: .member) == .blank)
    }

    @Test("a person who is not let in lands on the invite gate, never the journal")
    func waitlistedLandsOnTheGate() {
        #expect(route(signedIn(.waitlisted)) == .inviteGate)
        #expect(route(signedIn(.waitlisted), code: true) == .inviteGate)
    }

    @Test("an access state the app doesn't know fails closed: the gate, never the journal")
    func unknownFailsClosed() {
        #expect(route(signedIn(.unknown), seen: true) == .inviteGate)
    }

    @Test("suspended is paused, whatever else is true")
    func suspended() {
        #expect(route(signedIn(.suspended), code: true, seen: true) == .paused)
    }

    private typealias Flags = Store.PersonFlags.FirstRun

    @Test("approved sees you're in until begin was pressed on this phone, then the first run (FR.b1.root), then the journal once it is done")
    func approved() {
        #expect(route(signedIn(.approved)) == .youreIn)
        #expect(route(signedIn(.approved), seen: true) == .firstRun, "flags not known yet: the root holds; the table says first run")
        #expect(route(signedIn(.approved), seen: true, flags: Flags(started: true, done: false)) == .firstRun)
        #expect(
            route(signedIn(.approved), seen: true, flags: Flags(started: false, done: false)) == .firstRun,
            "begin without the flag (an older phone) still enters"
        )
        #expect(route(signedIn(.approved), seen: true, flags: Flags(started: true, done: true)) == .journal)
        #expect(route(signedIn(.approved), flags: Flags(started: true, done: false)) == .youreIn, "begin not pressed here: the moment first")
    }

    @Test("members and staff go straight to the journal, unless the first run was started on this phone and isn't done (made member mid-flow)")
    func members() {
        for access in [Session.AccessState.member, .staff] {
            #expect(route(signedIn(access)) == .journal)
            #expect(route(signedIn(access), seen: true) == .journal, "an existing account never sees the first run")
            #expect(route(signedIn(access), seen: true, flags: Flags(started: false, done: false)) == .journal)
            #expect(route(signedIn(access), seen: true, flags: Flags(started: true, done: true)) == .journal)
            #expect(route(signedIn(access), seen: true, flags: Flags(started: true, done: false)) == .firstRun)
        }
    }

    @Test("a waitlisted, unknown or suspended person never reaches the first run, whatever the flags say")
    func neverReachedWhenNotLetIn() {
        let mid = Flags(started: true, done: false)
        #expect(route(signedIn(.waitlisted), seen: true, flags: mid) == .inviteGate)
        #expect(route(signedIn(.unknown), seen: true, flags: mid) == .inviteGate)
        #expect(route(signedIn(.suspended), seen: true, flags: mid) == .paused)
        #expect(route(.signedOut(hasSignedInBefore: true, reason: .none), seen: true, flags: mid) == .signIn(returning: true))
    }

    @Test("locked is the blank canvas")
    func locked() {
        #expect(route(.locked, code: true) == .blank)
    }
}
