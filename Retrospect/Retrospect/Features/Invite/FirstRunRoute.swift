//
//  FirstRunRoute.swift
//  Which page a person lands on: contract 01 §3's launch table as one pure function, so the app root
//  (the wiring PR) only has to mount what this says. A signed-in person who is not let in yet lands on the
//  invite gate, never the journal; an access state the app doesn't know fails closed (the gate, which
//  re-reads access), never the journal.
//  FR.b1.root (founder go 28 Oct): the first run (ON-3–9, the questions) sits between "begin" and the journal.
//  It is routed on the person's flags, never on access alone: an approved person who pressed "begin" is in it
//  until it is done; a member is in it only if it was started on this phone and not done (the door made them a
//  member mid-flow), so an existing account never sees it.
//  Change 39 (F149, F178): the invite code comes first. A signed-out phone that has never signed in lands on the
//  gate (the ticket with empty tiles), not on sign-in; sign-in shows there only through one of the gate's two
//  doors, or after a code. A phone that has signed in before keeps "welcome back".
//
import Foundation

enum FirstRunRoute: Equatable {
    /// The phone hasn't been unlocked yet: the blank canvas, nothing read as signed out.
    case blank
    /// PI0: Sign in with Apple. `returning` is "welcome back".
    case signIn(returning: Bool)
    /// PI1: the promise (a code waits), the typed ticket, or the print (PI2 takes over from `ready`).
    case inviteGate
    /// "your account is paused."
    case paused
    /// PI2: "you're in", the person was let in and has not pressed "begin" on this phone.
    case youreIn
    /// ON-3–9: the first run's questions (later bites add the steps after them).
    case firstRun
    /// JR-1.
    case journal

    /// Why a signed-out person with no code left the gate for the sign-in page. Never kept beyond the launch.
    enum Door: Equatable, Sendable {
        /// "already a member? sign in" (F178): welcome back.
        case member
        /// "join the waitlist": the list is per account, so the first-time sign-in comes first.
        case waitlist
    }

    /// `firstRun`: the person's first-run flags; nil while not known. An approved person past "begin" is in the
    /// first run unless it is done; a member only when it was started here and not done.
    /// `door`: the gate's door the signed-out person chose, if any; it means nothing once a code waits or someone is signed in.
    static func route(
        session: Session.State, hasPendingCode: Bool, youreInSeen: Bool, firstRun: Store.PersonFlags.FirstRun? = nil, door: Door? = nil
    ) -> Self {
        switch session {
        case .locked:
            .blank
        case let .signedOut(hasSignedInBefore, _):
            hasPendingCode ? .inviteGate : signedOut(hasSignedInBefore: hasSignedInBefore, door: door)
        case let .signedIn(_, access):
            signedIn(access, youreInSeen: youreInSeen, firstRun: firstRun)
        }
    }

    /// Signed out, no code waiting. Signed in on this phone before: welcome back, as always. Otherwise the gate,
    /// unless the person took one of its doors.
    private static func signedOut(hasSignedInBefore: Bool, door: Door?) -> Self {
        if hasSignedInBefore {
            return .signIn(returning: true)
        }
        switch door {
        case .member: return .signIn(returning: true)
        case .waitlist: return .signIn(returning: false)
        case nil: return .inviteGate
        }
    }

    private static func signedIn(_ access: Session.AccessState, youreInSeen: Bool, firstRun: Store.PersonFlags.FirstRun?) -> Self {
        switch access {
        case .waitlisted, .unknown: .inviteGate
        case .suspended: .paused
        case .approved: youreInSeen ? (firstRun?.done == true ? .journal : .firstRun) : .youreIn
        case .member, .staff: firstRun.map { $0.started && !$0.done } == true ? .firstRun : .journal
        }
    }
}
