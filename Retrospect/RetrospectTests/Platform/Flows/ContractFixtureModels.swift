import Foundation
@testable import Retrospect

/// The response and request shapes the fixture tests decode. Contract 02's use the app's own
/// models; contract 00's are mirrors until PL1.1–PL1.7 land the real ones (which then replace
/// these here, so the same fixtures test them).
extension ContractFixtureTests {
    /// Contract 06 subset: the production account model, including additive optional fields.
    static let accountResponses: [String: (Data) throws -> Void] = [
        "account": decodesAccount,
        "account.minimal": decodesAccount,
        "account.apple": decodesAccount,
    ]

    private static func decodesAccount(_ bytes: Data) throws {
        _ = try JSONDecoder.contract.decode(Envelope<Backend.Account>.self, from: bytes)
    }

    struct Envelope<Payload: Decodable>: Decodable {
        let success: Bool
        let data: Payload
    }

    struct FailureBody: Decodable {
        let code: String
        let message: String
        let retryAfterSeconds: Int?
    }

    struct FailureEnvelope: Decodable {
        let success: Bool
        let error: FailureBody
    }

    // Contract 02 responses

    struct Today: Decodable {
        let date: String
        let entries: [Journal.Entry]
    }

    struct EntryBody: Decodable {
        let entry: Journal.Entry
    }

    struct EntryPage: Decodable {
        let entries: [Journal.Entry]
        let nextCursor: String?
    }

    struct Deleted: Decodable {
        let deleted: Bool
    }

    struct LatestBrief: Decodable {
        let brief: Journal.Brief?
        let enabled: Bool
        /// When the next brief runs; nil when none is scheduled (BE1.3).
        let nextAt: Date?
    }

    struct BriefPage: Decodable {
        let briefs: [Journal.Brief]
        let nextCursor: String?
    }

    struct Enabled: Decodable {
        let enabled: Bool
    }

    struct Guesses: Decodable {
        let guesses: [Journal.Guess]
        let speaking: Bool
    }

    struct Answer: Decodable {
        let status: Journal.Guess.Status
    }

    // Contract 02 requests

    struct EntryCreate: Decodable {
        let text: String
        let kind: Journal.Entry.Kind
        let clientEntryId: String
        let createdAt: Date
    }

    struct TextOnly: Decodable {
        let text: String
    }

    struct Verdict: Decodable {
        let verdict: Journal.GuessVerdict
    }

    struct About: Decodable {
        let kind: Journal.SourceRef.Kind
        let id: String
    }

    struct Correction: Decodable {
        let text: String
        let about: About?
    }

    struct CorrectionConfirm: Decodable {
        let kind: Journal.SourceRef.Kind
        let id: String
        let mode: Journal.CorrectionMode
        let note: String?
    }

    struct ConversationSend: Decodable {
        let text: String
        let clientTurnId: String
        let createdAt: Date
    }

    /// `POST /v2/conversation`'s answer (BE.conversation): a mirror until the chat seam (JR.chat.data) brings its own type.
    struct ConversationAnswer: Decodable {
        struct Reply: Decodable {
            let text: String
            let intent: String
            let used: [About]
        }

        let reply: Reply
    }

    // Contract 00 responses (mirrors, until PL1.7's invite types land)

    struct Received: Decodable {
        let received: Bool
    }

    struct Meta: Decodable {
        let minVersion: String
        let latestVersion: String
        let serverTime: Date
        let environment: String
    }

    // Contract 00 requests (mirrors)

    struct GoogleSignIn: Decodable {
        let idToken: String
        let rawNonce: String
    }

    struct PublicWaitlist: Decodable {
        let email: String
        let name: String
        let reason: String?
        let website: String
    }

    struct RedeemRequest: Decodable {
        let code: String
    }

    // Diagnostics (DG.1): the report and receipt are the real types (DG.5); the id lists stay a mirror.

    /// The report's top-level fields, every one required (both `diagnostics.request` fixtures carry them all).
    static let reportFields: Set<String> = [
        "reportId", "createdAt", "note", "environment", "account", "outbox", "performance", "events", "network", "failures", "crashes",
    ]

    struct DiagnosticsIds: Decodable {
        let routes: [String]
        let screens: [String]
        let sheets: [String]
        let controls: [String]
        let failures: [String]
    }

    /// Every mounted `/v2` route (BE.doorlist): a backend test holds the fixture equal to the router.
    struct DoorList: Decodable {
        let doors: [Door]

        struct Door: Decodable {
            let method: String
            let path: String
        }
    }
}
