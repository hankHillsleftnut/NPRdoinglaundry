//
//  You.swift
//  V2.you: what the You tab reads (Paper area 16IA-0: YO-1 you, YO-2 search, YO-3 a source, YO-4 a node,
//  YO-5 what i know about you). Pure values and the one protocol the pages talk to; today the sample
//  answers (Features/You/Sample), later the brain's doors do. Nothing here loads, logs or persists.
//
import Foundation

extension Flows {
    /// State descriptions never include a person's content, even when reflected.
    enum YouState<Value: Sendable>: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
        case loading
        case content(Value)
        case offline(Value?)
        case failed(Failure)

        var value: Value? {
            switch self {
            case let .content(value): value
            case let .offline(value): value
            case .loading, .failed: nil
            }
        }

        var description: String {
            switch self {
            case .loading: "loading"
            case .content: "content"
            case .offline: "offline"
            case .failed: "failed"
            }
        }

        var debugDescription: String {
            description
        }
    }

    struct NodeRef: Hashable, Sendable {
        let kind: String
        let id: String
    }

    /// How sure Retro is of something, as YO-5's answer rows show it: the words ("fairly sure") and
    /// a count of lit dots out of `HowSure.scale` (Paper 1T0Z-0: three of four lit for "fairly sure").
    struct HowSure: Hashable, Sendable {
        /// The dots a row draws.
        static let scale = 4

        let words: String
        /// 0…`scale`; clamped, so a bad value can't draw a fifth dot.
        let level: Int

        init(words: String, level: Int) {
            self.words = words
            self.level = min(max(level, 0), Self.scale)
        }
    }

    /// One answer Retro holds about you: the question it answers, the answer, how sure, and how many
    /// things it rests on (YO-5 c:answer-row/rest 1T0Z-0).
    struct KnownAnswer: Identifiable, Hashable, Sendable {
        let id: String
        let question: String
        let answer: String
        let howSure: HowSure
        /// "· from 9 things".
        let restsOn: Int
        /// The belief this row stands for, when it has an id to open it by.
        var ref: NodeRef? {
            id.isEmpty ? nil : NodeRef(kind: "answer", id: id)
        }
    }

    /// One area of your life on YO-5 ("work", "health", "family"): its answers, or, when Retro knows
    /// little, the one line it says instead (1SZZ-0: "i don't know much about your family yet…").
    struct KnownArea: Identifiable, Hashable, Sendable {
        let id: String
        let title: String
        let answers: [KnownAnswer]
        /// Shown when there are no answers yet.
        let quietLine: String?
    }

    /// Everything YO-5 shows: how many answers moved this week, then each area in order.
    struct WhatIKnow: Hashable, Sendable {
        /// "2 answers changed"; nil or 0 hides the row.
        let changedThisWeek: Int?
        let areas: [KnownArea]
    }
}

/// The You tab's seam: the pages ask only this.
@MainActor
protocol YouData: AnyObject {
    var isStopped: Bool { get }
    /// What is already held for YO-1 at rest (F256: the page's first frame); nil when nothing is.
    var heldAtRest: Flows.YouAtRest? { get }
    /// The areas already held for YO-5 (F256: the map's labels); nil when none are.
    var heldWhatIKnow: Flows.WhatIKnow? { get }
    /// YO-1 at rest: the question waiting, if any.
    func atRest() async -> Flows.YouState<Flows.YouAtRest>
    /// YO-2: what asking about yourself finds (or that nothing answers it).
    func ask(_ question: String) async -> Result<Flows.Answer, Flows.Failure>
    /// YO-2, while the answer is written (Y.live-steps): the sources found so far, quickly. Nil: not known
    /// (it failed, or this seam has no fast list); the page then says only what stage it is at.
    func found(_ question: String) async -> [Flows.SourceResult]?
    /// YO-4: a named node of the map.
    func node(_ ref: Flows.NodeRef) async -> Flows.YouState<Flows.Node>
    /// Your answer to a node's sheet.
    /// True when the word was kept (queued to send); false when it could not be, so the sheet must not look done.
    @discardableResult
    func answer(_ answer: Flows.NodeAnswer, node id: String) async -> Bool
    /// YO-5's areas and answers.
    func whatIKnow() async -> Flows.YouState<Flows.WhatIKnow>
    /// YO-3: one source by id; nil when it doesn't exist.
    func source(kind: String, id: String) async -> Flows.YouState<Flows.SourceEntry>
}

extension YouData {
    var isStopped: Bool {
        false
    }

    /// F256: what this seam already holds for YO-1 at rest, read synchronously so a page built again
    /// (a tab shown again, a new model) lays out with it from its first frame. nil: nothing held yet.
    var heldAtRest: Flows.YouAtRest? {
        nil
    }

    /// F256: the areas already held (YO-5), for the map's labels from the first frame. nil: none yet.
    var heldWhatIKnow: Flows.WhatIKnow? {
        nil
    }

    func found(_: String) async -> [Flows.SourceResult]? {
        nil
    }
}

extension Flows.YouState: Equatable where Value: Equatable {}

extension Flows.Failure {
    /// The shared failure vocabulary calls a missing resource `notFound`.
    static let offline = Self.network
    static let tooLong = Self(.tooLong)
    static func spent(retryAfter: Int?) -> Self { .spendLimited(retryAfterSeconds: retryAfter) }

    var searchLine: String {
        switch kind {
        case .network: "you're offline"
        case .spendLimited: "that's enough asking for today."
        case .tooLong: "keep your question to 200 characters."
        default: "retro couldn't reach your bank. try again."
        }
    }

    var canRetrySearch: Bool {
        kind == .network || kind == .server
    }

    static let gone = Self.notFound
    /// The belief the person called wrong: it is `gone` (equal to it) with its own line.
    static let saidNotRight = Self(.notFound, message: saidNotRightLine)
    static let saidNotRightLine = "you said this wasn't right."
    var isSaidNotRight: Bool {
        kind == .notFound && message == Self.saidNotRightLine
    }

    static let unavailable = Self.unknown
}

/// Keep the pure You models and endpoint descriptors together: duplicate Swift basenames
/// produce the same localized-string build output in the synchronized app target.
extension Backend {
    /// Contract 05, using the doors' as-built shapes. No content is logged or persisted.
    enum You {
        enum NodeKind: String, Flows.ContractEnum { case fact, answer, unknown }
        enum ClaimKind: String, Flows.ContractEnum { case fact, answer, pattern, goal, unknown }
        enum Sureness: String, Flows.ContractEnum {
            case hunch = "just a hunch", fairlySure = "fairly sure", verySure = "very sure", unknown
        }

        enum Via: String, Flows.ContractEnum, CaseIterable {
            case journal, voice, conversation, calendar, mail, health, document, saved, listening, other, unknown
        }

        enum SourceKind: String, Flows.ContractEnum { case entry, fact, answer, pattern, saved, turn, unknown }
        enum Stance: String, Flows.ContractEnum { case supports, contradicts, unknown }
        enum Slot: String, Flows.ContractEnum { case goals, state, tensions, people, threads, selfTalk, changed, unknown }
        enum AreaID: String, Flows.ContractEnum, CaseIterable {
            case who, want, `do`, attention, people, how, inTheWay, speak, unknown
        }

        struct NodeRef: Codable, Sendable, Equatable {
            let kind: NodeKind
            let id: String
        }

        struct ClaimRef: Codable, Sendable, Equatable {
            let kind: ClaimKind
            let id: String
        }

        struct SourceRef: Codable, Sendable, Equatable {
            let kind: SourceKind
            let id: String
            let label: String?
        }

        struct Evidence: Decodable, Sendable, Equatable {
            let source: SourceRef
            let via: Via
            let date: String?
            let excerpt: String
            let stance: Stance
        }

        struct PortraitLine: Decodable, Sendable, Equatable {
            let text: String
            let ref: ClaimRef?
            let at: Date?
            let evidence: [Evidence]

            private enum CodingKeys: String, CodingKey { case text, ref, at, evidence }
            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                text = try container.decode(String.self, forKey: .text)
                ref = try container.decodeIfPresent(ClaimRef.self, forKey: .ref)
                at = try container.decodeIfPresent(Date.self, forKey: .at)
                evidence = try container.decodeIfPresent([Evidence].self, forKey: .evidence) ?? []
            }
        }

        struct Portrait: Decodable, Sendable, Equatable {
            struct Section: Decodable, Sendable, Equatable {

                let slot: Slot
                let lines: [PortraitLine]
            }

            let builtAt: Date
            let sections: [Section]
            let empty: [Slot]
        }

        struct Node: Decodable, Sendable, Equatable {
            struct Claim: Decodable, Sendable, Equatable {
                let ref: ClaimRef
                let text: String
                let sureness: Sureness
                let isGuess: Bool
                let sourceCount: Int
                let movedAt: Date?
                let confirmed: Bool
                let canConfirm: Bool
            }

            struct Linked: Decodable, Sendable, Equatable {
                let ref: NodeRef
                let label: String
            }

            let ref: NodeRef
            let kindLabel: String
            let name: String
            let claim: Claim?
            let mentions: Int?
            let evidence: [Evidence]
            let evidenceTotal: Int
            let linked: [Linked]
            let question: NodeQuestion?
        }

        struct NodeQuestion: Decodable, Sendable, Equatable {
            enum Kind: String, Flows.ContractEnum { case samePerson, unknown }
            let id: String
            let kind: Kind
            let inYourWriting: String
            let inYourContacts: String
            let writingRef: NodeRef?
            let contactRef: NodeRef?
        }

        struct Understanding: Decodable, Sendable, Equatable {
            struct Moved: Decodable, Sendable, Equatable {
                let since: String?
                let answersChanged: Int
            }

            struct Answer: Decodable, Sendable, Equatable {
                let id: String
                let questionId: Int
                let question: String
                let answer: String
                let sureness: Sureness
                let dots: Int
                let isGuess: Bool
                let sourceCount: Int
                let confirmed: Bool
                let movedThisWeek: Bool
            }

            struct Area: Decodable, Sendable, Equatable {
                let id: AreaID
                let silent: Bool
                let answers: [Answer]
            }

            let asOf: String
            let moved: Moved
            let areas: [Area]
        }

        struct SearchMatch: Decodable, Sendable, Equatable {
            let start: Int
            let length: Int
        }

        struct Search: Decodable, Sendable, Equatable {
            struct Body: Codable, Sendable, Equatable {
                let query: String
                let clientSearchId: UUID
            }

            enum Outcome: String, Flows.ContractEnum { case found, abstained, unknown }
            enum Sure: String, Flows.ContractEnum { case certain, guess, unknown }
            enum Reason: String, Flows.ContractEnum { case nothingFound, notAnswered, couldNotWrite, ownWordsOnly, unknown }
            struct Sentence: Decodable, Sendable, Equatable {
                let text: String
                let cites: [Int]
                let sure: Sure
            }

            struct Abstain: Decodable, Sendable, Equatable {
                let reason: Reason
                let why: String?
            }

            struct Source: Decodable, Sendable, Equatable {

                let n: Int
                let source: SourceRef
                let via: Via
                let date: String?
                let snippet: String
                let matches: [SearchMatch]
                /// The source's name (Y.source-names). Nil from a server older than the change.
                var title: String?
                /// "doc", "your note", "mail": the kind word. Nil from an older server.
                var kindLabel: String?
            }

            let id: String
            let query: String
            let outcome: Outcome
            let sentences: [Sentence]
            let guessCount: Int
            let abstain: Abstain?
            let sources: [Source]
        }

        /// The sources found so far (Y.live-steps): the door's fast list, shown while the answer is written.
        struct Found: Decodable, Sendable, Equatable {
            struct Source: Decodable, Sendable, Equatable {
                let source: SourceRef
                let via: Via
                let date: String?
                let title: String
                let kindLabel: String
            }

            let id: String
            /// How many the search returned (at most 15): the one real number the page may show while it waits.
            let count: Int
            let sources: [Source]
        }

        struct Verdict: Decodable, Sendable, Equatable {
            enum Value: String, Flows.ContractEnum { case stillTrue, notRight, unknown }
            struct Body: Codable, Sendable, Equatable {
                let verdict: Value
                let note: String?
            }

            let confirmed: Bool
            let rejected: Bool
        }

        struct Source: Decodable, Sendable, Equatable {
            let source: SourceRef
            let via: Via
            let date: String?
            let title: String
            let body: String
            let url: String?
            let yourReason: String?
            /// "doc", "mail", "saved link" (Y.source-names). Nil from an older server.
            var kindLabel: String?
        }

        enum SourceStatus: String, Flows.ContractEnum {
            case connected, syncing, needsYou, notConnected, comingSoon, unknown
        }

        enum SourceWhere: String, Flows.ContractEnum { case onPhone, account, file, unknown }
        struct ListedSource: Decodable, Sendable, Equatable {
            let id: String
            let name: String
            let `where`: SourceWhere
            let status: SourceStatus
            let purpose: String
            let problem: String?
            let reads: String?
            let helpsMeSee: String?
            let lastReadAt: Date?
            let hasData: Bool
            let sharedGrant: String?
        }
    }
}

extension Backend.Endpoints {
    struct Portrait: Backend.Endpoint {
        struct Found: Decodable, Sendable, Equatable {
            let portrait: Backend.You.Portrait
        }

        typealias Response = Found
        var method: Backend.Method {
            .get
        }

        var path: Backend.PathTemplate {
            .youPortrait
        }
    }

    struct Understanding: Backend.Endpoint {
        struct Found: Decodable, Sendable, Equatable {
            let understanding: Backend.You.Understanding
        }

        typealias Response = Found
        var method: Backend.Method {
            .get
        }

        var path: Backend.PathTemplate {
            .youUnderstanding
        }
    }

    struct NodeByID: Backend.Endpoint {
        struct Found: Decodable, Sendable, Equatable {
            let node: Backend.You.Node
        }

        typealias Response = Found
        let kind: String
        let id: String
        var pathParameters: [String: String] {
            ["kind": kind, "id": id]
        }

        var method: Backend.Method {
            .get
        }

        var path: Backend.PathTemplate {
            .youNodeByKindByID
        }
    }

    struct SourceByID: Backend.Endpoint {
        struct Found: Decodable, Sendable, Equatable {
            let source: Backend.You.Source
        }

        typealias Response = Found
        let kind: String
        let id: String
        var pathParameters: [String: String] {
            ["kind": kind, "id": id]
        }

        var method: Backend.Method {
            .get
        }

        var path: Backend.PathTemplate {
            .youSourceByKindByID
        }
    }

    struct SourcesList: Backend.Endpoint {
        struct Found: Decodable, Sendable, Equatable {
            let sources: [Backend.You.ListedSource]
        }

        typealias Response = Found
        var method: Backend.Method {
            .get
        }

        var path: Backend.PathTemplate {
            .sources
        }
    }

    struct SearchYou: Backend.Endpoint {
        struct Found: Decodable, Sendable, Equatable {
            let search: Backend.You.Search
        }

        typealias Response = Found
        let body: Backend.You.Search.Body?
        let key: UUID
        init(body: Backend.You.Search.Body, key: UUID) {
            precondition(key == body.clientSearchId)
            self.body = body
            self.key = key
        }

        var method: Backend.Method {
            .post
        }

        var path: Backend.PathTemplate {
            .youSearch
        }

        var idempotencyKey: UUID? {
            key
        }

        var timeout: Duration {
            .seconds(30)
        }

        var retry: Backend.RetryPolicy {
            .never
        }
    }

    /// Y.live-steps: what the search has found so far. No LLM call; one embedding and hybrid search: short, one try, no key.
    struct SearchSourcesYou: Backend.Endpoint {
        struct Found: Decodable, Sendable, Equatable {
            let found: Backend.You.Found
        }

        typealias Response = Found
        let body: Backend.You.Search.Body?
        init(body: Backend.You.Search.Body) {
            self.body = body
        }

        var method: Backend.Method {
            .post
        }

        var path: Backend.PathTemplate {
            .youSearchSources
        }

        var timeout: Duration {
            .seconds(8)
        }

        var retry: Backend.RetryPolicy {
            .never
        }
    }

    struct ClaimVerdict: Backend.Endpoint {
        typealias Response = Backend.You.Verdict
        let kind: String
        let id: String
        let body: Backend.You.Verdict.Body?
        let key: UUID
        init(kind: String, id: String, body: Backend.You.Verdict.Body, key: UUID) {
            self.kind = kind
            self.id = id
            self.body = body
            self.key = key
        }

        var method: Backend.Method {
            .post
        }

        var path: Backend.PathTemplate {
            .youClaimVerdict
        }

        var pathParameters: [String: String] {
            ["kind": kind, "id": id]
        }

        var idempotencyKey: UUID? {
            key
        }

        var retry: Backend.RetryPolicy {
            .never
        }
    }
}
