//
//  InviteScenario.swift
//  PI1 + PI2 on sample data: one case per state a page draws. The raw values are the launcher's
//  `-State` names (T02, `-Screen PI1` or `-Screen PI2`). Invented names only ("priya", "sam");
//  the code is the contract fixture's invented one and never a real code.
//
import Foundation

enum InviteScenario: String, CaseIterable, Sendable {
    // PI1
    case promise, promiseNeutral, signingIn, signInFailed
    case typed, typedWrong, typedFilled
    /// Change 39: the first screen. Signed out, the ticket with empty tiles and "already a member? sign in".
    case typedSignedOut, typedSignedOutUnconfirmed, typedSignedOutOffline
    /// The same screen typing the sample code by itself, for film strips: the tiles fill, then the promise.
    case typedSignedOutPlay
    /// Ten characters of an older, 13-character code: the row has re-flowed to 13 tiles.
    case typedLong
    case used, expired, offline, rateLimited
    case waitlistSheet, waitlisted, suspended
    // PI2
    case printing, ready, tearing, sealing, tearOffline, tearRefused
    case torn, youreIn, youreInStatic, noName
    /// A new 8-character code on the stub, ready to tear.
    case readyShort
    case reduceMotionReady = "reduceMotion.ready"

    static let pi1: [InviteScenario] = [
        .promise, .promiseNeutral, .signingIn, .signInFailed, .typed, .typedWrong, .typedFilled, .typedLong,
        .used, .expired, .offline, .rateLimited, .waitlistSheet, .waitlisted, .suspended,
        .typedSignedOut, .typedSignedOutUnconfirmed, .typedSignedOutOffline, .typedSignedOutPlay,
    ]
    static let pi2: [InviteScenario] = [
        .printing, .ready, .tearing, .sealing, .tearOffline, .tearRefused, .torn, .youreIn, .youreInStatic, .noName, .readyShort,
        .reduceMotionReady,
    ]
}

/// The fixture's invented values (`fixtures/01/invite.check.usable.json`), and nobody's real code.
enum SampleInvite {
    static let code = "7KQ2M9XD4RTAB"
    /// A new 8-character code (F161). Not the first 8 of `code`, so the sample can show both.
    static let shortCode = "M9XD7KQ2"
    static let face = Session.TicketFace(from: "priya", kind: .member, serial: 412, issuedOn: "2026-10-19")
    static let youreIn = Session.YoureIn(invitedBy: "priya", serial: 412, redeemedOn: "2026-10-21", animate: true)
    static let firstName = "sam"
}
