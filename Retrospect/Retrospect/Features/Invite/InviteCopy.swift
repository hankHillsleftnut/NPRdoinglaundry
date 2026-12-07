//
//  InviteCopy.swift
//  PI1/PI2: every word on the invite pages, in one place for review (lowercase, the founder's).
//  The lean strings from docs/team/flows/first-run/views.md §A; the phase and the notice decide
//  which line shows. The inviter's name appears only when the preview or the check said it.
//
import Foundation

extension InviteModel {

    // MARK: Signed out (T1)

    /// "an invitation · from priya", or nothing when the preview isn't live.
    var promiseLabel: String? {
        guard let name = preview?.from, !name.isEmpty else { return nil }
        return "an invitation · from \(name)"
    }

    var promiseTitle: String {
        guard let name = preview?.from, !name.isEmpty else { return "a place, kept for you." }
        return "\(name) kept a place for you."
    }

    /// The line under the slot while signed out.
    var promiseLine: String {
        switch phase {
        case .signingIn: "signing you in…"
        case let .waiting(wait): wait == .offline ? "waiting for a connection" : "that didn't go through. we'll try again."
        default: notice == .signInFailed ? "that didn't work. nothing is lost; try again." : "sign in and your ticket prints."
        }
    }

    static let legal = "by accepting you agree to the terms · privacy"

    // MARK: Under the ticket

    /// F240: the real remaining wait, in words: "a minute", "12 minutes", "an hour", "3 hours" (rounded up).
    static func wait(seconds: Int) -> String {
        let minutes = max(1, (seconds + 59) / 60)
        if minutes < 60 {
            return minutes == 1 ? "a minute" : "\(minutes) minutes"
        }
        let hours = (minutes + 59) / 60
        return hours == 1 ? "an hour" : "\(hours) hours"
    }

    /// f190: the action under a code the signed-out preview couldn't confirm.
    static let checkBySignInAction = "sign in to check it"

    var caption: String? {
        switch phase {
        case .typed: typedCaption
        case .printing: "printing your ticket…"
        case .ready: readyCaption
        case .sealing: notice == .sealing ? "sealing it…" : "keep going."
        case .torn: "it's yours."
        case let .refused(reason): refusedCaption(reason)
        case .promise, .signingIn, .waiting, .youreIn, .suspended, .alreadyIn: nil
        }
    }

    /// Only what went wrong, or that the person is on the list.
    private var typedCaption: String? {
        if waitlist == .joined {
            return "you're on the list."
        }
        switch notice {
        case .wrongCode: return "that code didn't work. check it, or ask for a new one."
        case .unconfirmed: return "we couldn't check that code yet. sign in to check it."
        case .rateLimited: return "too many tries. try again in \(Self.wait(seconds: lockSeconds))." // F240
        case .typeOffline: return "no connection. nothing was used; try again."
        case .typeFailed: return "that didn't go through. try again."
        default: return nil
        }
    }

    private var readyCaption: String {
        switch notice {
        case .sealOffline: "waiting for a connection. nothing was used."
        case .sealFailed: "that didn't go through. nothing was used; try again."
        case .rateLimited: "too many tries. try again in \(Self.wait(seconds: lockSeconds))."
        default: keepGoing ? "keep going." : (firstName.map { "it's yours to take, \($0)." } ?? "it's yours to take.")
        }
    }

    private func refusedCaption(_ reason: Session.Refusal) -> String {
        if notice == .justUsed {
            return "someone else used this one just now."
        }
        switch reason {
        case .used: return "this one's been used. ask for another, or join the waitlist."
        case .expired: return "this one has expired. ask for another, or join the waitlist."
        case .invalid: return "that code didn't work. ask for another, or join the waitlist."
        }
    }

    /// What VoiceOver hears when something fails or is refused: the same words the page shows
    /// (checklist 2; the brief's "every failure announces the SAME words it shows").
    var spokenFailure: String? {
        switch phase {
        case .promise where notice == .signInFailed, .waiting: promiseLine
        // the same words the stub shows
        case .typed where notice != nil, .ready where notice != nil, .refused: stubInstruction()?.words
        default: nil
        }
    }

    var isRefusedOrWaiting: Bool {
        switch phase {
        case .refused, .waiting: true
        default: false
        }
    }

    /// Founder 7 Dec (decided, layout C, "the ticket says it"): the one line printed on the stub, under the
    /// perforation: what to do next, or what went wrong in its place. Nothing is written under the ticket.
    func stubInstruction(reduceMotion: Bool = false) -> RTicketInstruction? {
        switch phase {
        case .typed: typedInstruction
        case .printing: RTicketInstruction(words: "printing…", tone: .quiet)
        case .ready: readyInstruction(reduceMotion: reduceMotion)
        // the line stays put while the paper peels: it is printed on the stub that curls
        case .sealing where notice == .sealing: RTicketInstruction(words: "sealing it…", tone: .quiet)
        case .sealing: tearInstruction(reduceMotion: reduceMotion)
        case .torn, .youreIn: RTicketInstruction(words: "it's yours.", tone: .quiet)
        case let .refused(reason): refusedInstruction(reason)
        case .promise, .signingIn, .waiting, .suspended, .alreadyIn: nil
        }
    }

    private var typedInstruction: RTicketInstruction {
        if waitlist == .joined {
            return RTicketInstruction(words: "you're on the list. a friend's link still works.", tone: .quiet)
        }
        switch notice {
        case .wrongCode: return Self.warning("that code didn't work. check it, or ask for another.")
        case .unconfirmed: return Self.warning("we couldn't check that code yet. sign in to check it.")
        case .rateLimited: return Self.warning("too many tries. try again in \(Self.wait(seconds: lockSeconds)).")
        case .typeOffline: return Self.warning("no connection. nothing was used; try again.")
        case .typeFailed: return Self.warning("that didn't go through. try again.")
        default: return RTicketInstruction(words: "type your code here", tone: .lead)
        }
    }

    private func readyInstruction(reduceMotion: Bool) -> RTicketInstruction {
        switch notice {
        case .sealOffline: Self.warning("waiting for a connection. nothing was used.")
        case .sealFailed: Self.warning("that didn't go through. nothing was used; try again.")
        case .rateLimited: Self.warning("too many tries. try again in \(Self.wait(seconds: lockSeconds)).")
        default: tearInstruction(reduceMotion: reduceMotion)
        }
    }

    private func tearInstruction(reduceMotion: Bool) -> RTicketInstruction {
        RTicketInstruction(words: reduceMotion ? "hold the tag to tear" : "tear along here →", tone: .lead)
    }

    private func refusedInstruction(_ reason: Session.Refusal) -> RTicketInstruction {
        if notice == .justUsed {
            return Self.warning("someone else used this one just now.")
        }
        switch reason {
        // the stub's own label already says "already used" or "expired"
        case .used, .expired: return RTicketInstruction(words: "ask for another code.", tone: .quiet)
        case .invalid: return Self.warning("that code didn't work. ask for another.")
        }
    }

    private static func warning(_ words: String) -> RTicketInstruction {
        RTicketInstruction(words: words, tone: .warning)
    }

    /// Where the waitlist is offered.
    enum WaitlistPlace: Equatable {
        /// The typed ticket: a secondary button at the page's foot, where "one use · yours alone" was (founder, 26 Oct).
        case foot
        /// A refusal: the text link under the caption, as before.
        case link
    }

    static let waitlistAction = "no invitation? join the waitlist"

    /// F178: how an existing member gets in on a new phone.
    static let memberAction = "already a member? sign in"

    /// Founder 7 Dec (decided): everything auxiliary is one quiet centred line at the foot,
    /// "paste link · waitlist · sign in". Each item's spoken name says the whole thing.
    static let footPaste = "paste link"
    static let footPasteSpoken = "paste your invite link"
    static let footWaitlist = "waitlist"
    static let footSignIn = "sign in"

    /// Only on the signed-out ticket (change 39): signed in there is nobody to sign in, and the promise has its own button.
    var offersMemberSignIn: Bool {
        // second review, finding 9: one way to sign in at a time; "sign in to check it" wins while it shows
        signedOut && phase == .typed && notice != .unconfirmed
    }

    var waitlistPlace: WaitlistPlace? {
        switch phase {
        case .typed: waitlist != .joined ? .foot : nil
        case .refused: .link
        default: nil
        }
    }

    var offersWaitlist: Bool {
        waitlistPlace != nil
    }

    // MARK: You're in (T5)

    var youreInTitle: String {
        firstName.map { "you're in, \($0)." } ?? "you're in."
    }

    var youreInLine: String {
        if let name = youreIn?.invitedBy ?? face?.from, !name.isEmpty {
            return "\(name) gave you this. make it count."
        }
        return "someone kept this for you. make it count."
    }

    static let pausedTitle = "your account is paused."
    static let alreadyInToast = "you're already in."

    // MARK: The ticket's face

    var stubLabel: RTicketStubLabel {
        switch phase {
        case .refused(.used): .used
        case .refused(.expired): .expired
        default: .admitsOne
        }
    }

    /// The stub's date: when it was torn, else the day the invite was made.
    var stubDate: String {
        TicketText.date(youreIn?.redeemedOn ?? face?.issuedOn)
    }

    /// The code the stub shows: the typed tiles, or the link's code once the check knew it.
    var shownTiles: String {
        phase == .typed || printedCode.isEmpty ? tiles : printedCode
    }
}
