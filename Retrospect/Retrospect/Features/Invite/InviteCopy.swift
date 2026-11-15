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

    /// The line under the ticket (SF 17, secondary).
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

    /// Only what went wrong, or that the person is on the list: the resting line is the pill (`hint`).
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
        case .typed where notice != nil, .ready where notice != nil, .refused: caption
        default: nil
        }
    }

    var isRefusedOrWaiting: Bool {
        switch phase {
        case .refused, .waiting: true
        default: false
        }
    }

    /// The second line under the ticket, when there is one.
    var subcaption: String? {
        if phase == .typed, waitlist == .joined {
            return "if a friend sends you a link first, open it and you're in."
        }
        return nil
    }

    /// The pill under the caption (board `2ISG-0`): not pressable. On the typed ticket it carries the
    /// resting line (founder, 26 Oct: "type it in" in the pill's small type; "the tear unlocks" is gone);
    /// whenever the caption has words (a failure, "you're on the list.") they take its place.
    var hint: String? {
        switch phase {
        // f192: nobody signed in and no link: most people never had one
        case .typed where typedCaption == nil: signedOut ? "have an invite code? type it in." : "the link didn't bring the code? type it in."
        case .ready where !keepGoing && notice == nil: "swipe along the line to tear →"
        default: nil
        }
    }

    /// The small line where the sign-in buttons were.
    var footer: String? {
        switch phase {
        case .printing, .ready, .sealing: "one use · once it's torn, it's yours"
        case .torn: "the stub stays with you"
        case .refused: "one use · yours alone"
        default: nil // the typed ticket's foot is the waitlist button (founder, 26 Oct)
        }
    }

    /// Where the waitlist is offered.
    enum WaitlistPlace: Equatable {
        /// The typed ticket: a secondary button at the page's foot, where "one use · yours alone" was (founder, 26 Oct).
        case foot
        /// A refusal: the text link under the caption, as before.
        case link
    }

    static let waitlistAction = "no invitation? join the waitlist"

    /// F178: how an existing member gets in on a new phone, a quiet link under the code boxes.
    static let memberAction = "already a member? sign in"
    /// #39: beside the system Paste button, when a link or a code may be on the pasteboard.
    static let pasteLead = "got your invite link?"
    /// The Paste button's spoken name (its own label is the system's "Paste").
    static let pasteSpoken = "paste invite"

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
