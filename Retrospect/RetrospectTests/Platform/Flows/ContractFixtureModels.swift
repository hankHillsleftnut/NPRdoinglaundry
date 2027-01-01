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

    // Contracts 01 and 03: mirrors for doors whose app seams land later.

    struct AnswersList: Decodable {
        let answers: [FirstRunAnswer.Answer]
        let count: Int
    }

    struct DeviceRegister: Decodable {
        let token: String
        let environment: String
        let appVersion: String
    }

    struct Entitlement: Decodable {
        let active: Bool
        let productId: String?
        let inTrial: Bool?
        let expiresAt: Date?
        let willRenew: Bool?
        let environment: String?
    }

    struct GoalCandidates: Decodable {
        struct Goal: Decodable {
            let title: String
            let description: String
            let because: String
            let quote: String
        }

        let goals: [Goal]
    }

    struct JobCreate: Decodable {
        let kind: String
    }

    /// Contract 01's first-episode progress (CT.03-first keeps these fixtures for the later jobs door).
    struct FirstJob: Decodable {
        struct Job: Decodable {
            struct Failed: Decodable {
                let code: String
                let retryable: Bool
            }

            let id: String
            let kind: String
            let step: String
            let stepIndex: Int
            let startedAt: Date
            let estimateSeconds: Int?
            let episodeId: String?
            let failed: Failed?
        }

        let job: Job?
    }

    /// Contract 01's next question in the onboarding chat: what the app sends. The app has no such call yet.
    struct NextTurnSend: Decodable {
        struct Turn: Decodable {
            let role: String
            let text: String
            let questionId: String?
            let outcome: String?
            let via: String?
            let unclear: Bool?
        }

        let turnId: String
        let turns: [Turn]
        let connected: [String]
    }

    /// The one next thing Retro says, and what it rests on.
    struct NextTurn: Decodable {
        struct Basis: Decodable {
            let kind: String
            let quote: String
        }

        let turnId: String
        let questionId: String
        let move: String
        let say: String
        let basis: [Basis]
        let stage: String
    }

    struct KnowsYou: Decodable {
        let level: String
        let connectedSources: Int
        let answers: Int
    }

    struct QuestionKeys: Decodable {
        let keys: [String]
    }

    struct Source: Decodable {
        let id: String
        let name: String
        let purpose: String
        let kind: String
        let state: String
        let group: String
    }

    struct SourcesList: Decodable {
        let sources: [Source]
    }

    struct SourceConnected: Decodable {
        let source: Source
    }

    struct SourceAccount: Decodable {
        let authUrl: URL
    }

    struct SourceGrant: Decodable {
        let granted: Bool
    }

    /// Push payloads are bare objects, not backend envelopes. The two contracts carry different ids.
    struct EpisodePush: Decodable {
        struct APS: Decodable {
            struct Alert: Decodable {
                let title: String?
                let body: String
            }

            let alert: Alert
            let sound: String
            let mutableContent: Int?
            let threadID: String?
            let category: String?

            private enum CodingKeys: String, CodingKey {
                case alert, sound, category
                case mutableContent = "mutable-content"
                case threadID = "thread-id"
            }
        }

        let aps: APS
        let kind: String
        let path: String
        let id: String?
        let noteId: String?
        let episodeId: String?
    }

    struct BriefByID: Decodable {
        let brief: Journal.Brief
    }

    struct ClaimBody: Decodable {
        struct Claim: Decodable {
            struct Moment: Decodable {
                let episodeId: String
                let episodeTitle: String
                let startSeconds: Double?
                let quote: String
                let inThisEpisode: Bool
            }

            struct Evidence: Decodable {
                struct Row: Decodable {
                    let kind: String
                    let id: String
                    let date: String
                    let excerpt: String
                    let opens: About?
                }

                let rows: [Row]
                let total: Int
                let nextCursor: String?
            }

            let id: String
            let kind: String
            let register: String
            let text: String
            let basis: String
            let sureness: String?
            let guess: Journal.Guess?
            let moments: [Moment]
            let evidence: Evidence
            let correct: About?
        }

        let claim: Claim
    }

    struct FeedbackRequest: Decodable {
        let clientFeedbackId: String
        let verdict: String
        let text: String
        let given: String
    }

    struct FeedbackResponse: Decodable {
        struct Feedback: Decodable {
            let id: String
            let verdict: String
            let createdAt: Date
        }

        let feedback: Feedback
    }

    struct PodcastJob: Decodable {
        struct Job: Decodable {
            let id: String
            let kind: String
            let state: String
            let stage: String?
            let episodeId: String?
            let readyAt: Date?
            let createdAt: Date
            let finishedAt: Date?
        }

        let job: Job
    }
}
