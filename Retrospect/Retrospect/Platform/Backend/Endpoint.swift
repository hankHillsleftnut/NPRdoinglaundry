import Foundation

extension Backend {
    enum Method: String, Sendable {
        case get = "GET", post = "POST", put = "PUT", patch = "PATCH", delete = "DELETE"
    }

    /// Every `/v2` path the app calls, as the contract writes it (`:id` for a
    /// parameter). Logs carry these, never a filled-in URL. Grows a case per door,
    /// and each new case gets its fixed line in `Platform.Log.SystemSink`.
    enum PathTemplate: String, Sendable, CaseIterable {
        case meta = "/v2/meta"
        case diagnostics = "/v2/diagnostics"
        /// Contract 00 §5b: what the app did, a few events at a time, at most once.
        case events = "/v2/events"
        /// Contract 00 §5c: a line to us, "what's going on?".
        case feedback = "/v2/feedback"
        case entries = "/v2/entries"
        case entriesToday = "/v2/entries/today"
        case briefsLatest = "/v2/briefs/latest"
        case guesses = "/v2/guesses"
        case entryByID = "/v2/entries/:id"
        case authApple = "/v2/auth/apple"
        case authGoogle = "/v2/auth/google"
        case authRefresh = "/v2/auth/refresh"
        case authSignout = "/v2/auth/signout"
        case access = "/v2/access"
        case waitlist = "/v2/waitlist"
        case invitesCheck = "/v2/invites/check"
        case invitesRedeem = "/v2/invites/redeem"
        case invitesMine = "/v2/invites/mine"
        /// The one public door outside `/v2` (contract 01 §2.1): the ticket's face for a link, signed out.
        case invitePreview = "/public/invites/:code"
        case guessByID = "/v2/guesses/:id"
        /// Contract 06 §8: `DELETE` deletes the person's account (PL3.7g.min).
        case account = "/v2/account"
        /// Contract 03 §2: the podcasts library (FR.doors).
        case podcasts = "/v2/podcasts"
        /// Contract 03 §3 (and 01 §6, the first episode): one episode with its signed audio link.
        case episodeByID = "/v2/episodes/:id"
        /// Contract 03 §5: "more like this" / "less like this" on an episode (PC.feedback), through the outbox.
        case episodeFeedback = "/v2/episodes/:id/feedback"
        /// Contract 01 §4: one first-run answer, keyed by its `clientEntryId`.
        case onboardingAnswers = "/v2/onboarding/answers"
        /// Contract 01 §3: first run is over (approved → member).
        case onboardingComplete = "/v2/onboarding/complete"
        /// WK.onboarding-voice: a short reflection of one spoken answer, said back before the next question.
        case onboardingReflect = "/v2/onboarding/reflect"
        /// F338: Retro's short lines in a real voice (never the phone's own).
        case voiceSpeak = "/v2/voice/speak"
        /// Change 48 (F260): getting ready's thinking-aloud lines, from the first read of calendar and mail.
        case onboardingDreaming = "/v2/onboarding/dreaming"
        case youPortrait = "/v2/you/portrait"
        case youUnderstanding = "/v2/you/understanding"
        case youNodeByKindByID = "/v2/you/nodes/:kind/:id"
        case youClaimVerdict = "/v2/you/claims/:kind/:id/verdict"
        case youSearch = "/v2/you/search"
        case youSearchSources = "/v2/you/search/sources"
        case youSourceByKindByID = "/v2/you/sources/:kind/:id"
        /// Contract 06 §4: the places Retro can learn from, and their state (CN.google).
        case sources = "/v2/sources"
        /// Contract 06 §4: start connecting an account source (the browser sign-in).
        case sourceConnect = "/v2/sources/:id/connect"
        /// Contract 01 §5: how well Retro knows the person.
        case knowsYou = "/v2/knows-you"
        /// Contract 06 §4 (BE.sources.device): an on-phone source was allowed on this phone.
        case sourceConnected = "/v2/sources/:id/connected"
        /// Contract 06 §4 (BE.sources.device): days of what the phone read, in batches.
        case sourceBatches = "/v2/sources/:id/batches"
        case goalsRead = "/v2/goals/read"
        /// Contract 02 §3: the morning brief switch (ST.live.brief).
        case briefsEnabled = "/v2/briefs/enabled"
        /// Contract 02 §3 / 03 §6: one brief by id, with its signed audio when voiced (any day's, from the podcasts lead).
        case briefByID = "/v2/briefs/:id"
        /// Contract 02 §2 (BE.conversation): what the person wrote reaches Retro once; the reply comes back whole.
        case conversation = "/v2/conversation"
        /// Contract 02 §2b (24b): one message into the endless journal; the server picks its thread.
        case journalMessages = "/v2/journal/messages"
        /// Contract 02 §2b: the threads, newest activity first.
        case threads = "/v2/threads"
        /// Contract 02 §2b: one thread's messages, in the server's order.
        case threadByID = "/v2/threads/:id"
        /// Contract 02 §2b: Retro's reply to one message, stored as Retro's message in the thread.
        case threadReply = "/v2/threads/:id/messages/:mid/reply"
    }

    /// Doors a diagnostics report never names, so the client records no request row for them: the signed-out
    /// preview (outside `/v2`), and the account door (the backend's route list is closed, and the report would
    /// outlive the account it describes).
    static let unrecordedPaths: Set<PathTemplate> = [.invitePreview, .account]

    /// The body of a request that sends none.
    struct NoBody: Encodable, Sendable {}

    /// One door: what to send and what comes back. The client turns it into a
    /// request and its response into `Response` or a `Backend.Failure`.
    protocol Endpoint: Sendable {
        associatedtype Body: Encodable & Sendable = Backend.NoBody
        associatedtype Response: Decodable & Sendable

        var method: Backend.Method { get }
        var path: Backend.PathTemplate { get }
        /// Values for the template's `:name` parameters, percent-encoded by the client.
        var pathParameters: [String: String] { get }
        var query: [URLQueryItem] { get }
        var body: Body? { get }
        /// False only for the contract's public doors.
        var requiresAuth: Bool { get }
        /// How long one send may take. The client caps it at `Backend.Client.longestTimeout`.
        var timeout: Duration { get }
        /// When to send again (defaults by method and key: `RetryPolicy.default`).
        var retry: Backend.RetryPolicy { get }
        /// Set on every write the contract marks idempotent: the entity's own id.
        var idempotencyKey: UUID? { get }
    }

    /// The doors, one type each.
    enum Endpoints {}
}

extension Backend.Endpoint {
    var pathParameters: [String: String] {
        [:]
    }

    var query: [URLQueryItem] {
        []
    }

    var requiresAuth: Bool {
        true
    }

    var timeout: Duration {
        .seconds(20)
    }

    var idempotencyKey: UUID? {
        nil
    }

    var retry: Backend.RetryPolicy {
        .default(for: method, hasIdempotencyKey: idempotencyKey != nil)
    }
}

extension Backend.Endpoint where Body == Backend.NoBody {
    var body: Body? {
        nil
    }
}
