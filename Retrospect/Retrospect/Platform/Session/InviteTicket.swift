import Foundation

extension Session {
    /// A code as the person has it, made canonical: uppercase, no spaces or
    /// dashes, Crockford base32 with `I`/`L` read as `1` and `O` as `0`, and
    /// exactly 8 characters (codes made from now on, F161) or 13 (every code
    /// made before, which keep working). The two are told apart by length
    /// alone. Anything else isn't a code and is never sent.
    enum InviteCode {
        static let shortLength = 8
        static let longLength = 13
        static let alphabet = Set("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

        static func isWhole(_ count: Int) -> Bool {
            count == shortLength || count == longLength
        }

        static func normalise(_ raw: String) -> String? {
            let cleaned = raw.uppercased().compactMap { character -> Character? in
                switch character {
                case " ", "-": nil
                case "I", "L": "1"
                case "O": "0"
                default: character
                }
            }
            guard isWhole(cleaned.count), cleaned.allSatisfy(alphabet.contains) else { return nil }
            return String(cleaned)
        }
    }

    /// Why the ticket can't be used.
    enum Refusal: Sendable, Equatable {
        case used, expired, invalid
    }

    /// Why the ticket is waiting rather than printed: the code is kept and
    /// the check runs again on the next active scene or connection.
    enum Wait: Sendable, Equatable {
        case offline
        case rateLimited(retryAfterSeconds: Int?)
        case failed
    }

    /// The "you're in" moment: who vouched, and the stub's number and date.
    struct YoureIn: Sendable, Equatable {
        let invitedBy: String?
        let serial: Int?
        let redeemedOn: String?
        /// False for a relaunch between the tear and "begin": shown, not torn again.
        let animate: Bool
    }

    /// What the invite screen shows.
    enum Ticket: Sendable, Equatable {
        /// Nothing to show: no pending code, or the person is already in.
        case none
        /// The code can be redeemed now: the ticket prints with this face.
        case printing(TicketFace)
        /// The code can't be used; the face when the server gave one.
        case refused(TicketFace?, Refusal)
        /// Checked later: the code is kept.
        case waiting(Wait)
        case youreIn(YoureIn)
        /// Typed while signed out (change 39): the public door says the code is live, so it is kept and waits for
        /// sign-in, when it is checked like a link's. The face is who kept the place, when the door gave one.
        /// A courtesy for the screen and nothing more: it lets nobody in.
        case promised(TicketFace?)
    }

    /// What a tear came to.
    enum TearOutcome: Sendable, Equatable {
        case yours(YoureIn)
        /// Someone else used it meanwhile; the code is gone.
        case used
        /// It expired, or was never a code; the code is gone.
        case refused(Refusal)
        /// Nothing changed: the code and the tear's key are kept for the next try.
        case offline
        case rateLimited(retryAfterSeconds: Int?)
        case failed
        /// No pending code to redeem.
        case nothingToRedeem
    }

    /// What the invite screens read to know whether a code is waiting (PI1's
    /// root: signed out with a code shows the ticket's page). `InviteCenter`
    /// implements it; screens fake it.
    @MainActor
    protocol InvitePending: AnyObject {
        /// True while a code waits in the pending slot: from a link, or typed
        /// and usable, until the tear spends it or the server drops it. The slot
        /// belongs to the phone, not the person, so a sign-out keeps it.
        var hasPendingCode: Bool { get }
    }
}
