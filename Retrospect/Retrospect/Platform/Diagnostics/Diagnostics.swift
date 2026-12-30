import Foundation

extension Platform {
    /// What the app did in the person's recent sessions, kept on the phone for
    /// "send a report" (docs/team/flows/diagnostics.md). Every record is ids
    /// from closed lists, numbers, booleans and times: the types can't carry
    /// entry words, a name, a search or an email. The lists are the backend's
    /// (`fixtures/00/diagnostics.ids.json`); a test holds them equal.
    enum Diagnostics {}
}

extension Platform.Diagnostics {
    /// Where records go: the `Recorder` in the app, a spy in tests.
    protocol Sink: Sendable {
        func record(_ record: Record) async
        /// Which person's store records go to now; it moves on at every sign-out. A request reads it when it starts.
        var generation: Int { get }
        /// Keeps `record` only if the sink is still in `generation`: a request that started before a sign-out never
        /// reaches the next person's store.
        /// No default on purpose: a default would quietly win over the recorder's own and keep late rows.
        func record(_ record: Record, startedIn generation: Int) async
    }
}

// MARK: - The closed lists
// `Screen`, `Sheet`, `Control` and `Route` (the ids a door bite adds to) live in `DiagnosticsIds.generated.swift`;
// `Route.init(_:)` in `Diagnostics+RouteMapping.swift`. The lists below change only with the contract.

extension Platform.Diagnostics {
    enum Permission: String, CaseIterable, Codable, Sendable {
        case microphone, notifications, health, calendar, photos, contacts, speech
    }

    /// A `Flows.Failure` kind, as the report names it.
    enum FailureKind: String, CaseIterable, Codable, Sendable {
        case network, server
        case notFound = "not_found"
        case rateLimited = "rate_limited"
        case spendLimited = "spend_limited"
        case updateRequired = "update_required"
        case signedOut = "signed_out"
        case inviteRequired = "invite_required"
        case suspended
        case invalidCredentials = "invalid_credentials"
        case inviteInvalid = "invite_invalid"
        case inviteUsed = "invite_used"
        case inviteExpired = "invite_expired"
        case invalid, unknown
    }

    /// Contract 00 §2's error codes (and §4's invite codes): the only codes a
    /// network record may carry. A code outside the list is recorded as none.
    enum ErrorCode: String, CaseIterable, Codable, Sendable {
        case invalidRequest = "invalid_request"
        case invalidCredentials = "invalid_credentials"
        case unauthenticated
        case sessionRevoked = "session_revoked"
        /// The refresh of an account under deletion (contract 00 §3).
        case accountDeleted = "account_deleted"
        case inviteRequired = "invite_required"
        case suspended
        case notFound = "not_found"
        case idempotencyMismatch = "idempotency_mismatch"
        case updateRequired = "update_required"
        case rateLimited = "rate_limited"
        case spendLimited = "spend_limited"
        case subscriptionRequired = "subscription_required"
        case upstreamTimeout = "upstream_timeout"
        case upstreamUnavailable = "upstream_unavailable"
        case `internal`
        case inviteInvalid = "invite_invalid"
        case inviteUsed = "invite_used"
        case inviteExpired = "invite_expired"
    }

    enum Idempotency: String, CaseIterable, Codable, Sendable {
        case new, replayed
    }

    enum CrashKind: String, CaseIterable, Codable, Sendable {
        case crash, hang
    }
}

// MARK: - The records

extension Platform.Diagnostics {
    /// One thing that happened in the app, in the report's own shape
    /// (`{"kind":"screen_shown","screen":"journal"}`).
    enum Event: Equatable, Sendable {
        case appLaunch
        case appForeground
        case appBackground
        case screenShown(Screen)
        case screenLeft(Screen)
        case controlTapped(Control, on: Screen)
        case sheetOpened(Sheet)
        case sheetClosed(Sheet)
        /// A playback item's id (an episode or brief id), never its title.
        case playbackStarted(itemID: UUID, positionMs: Int)
        case playbackPaused(itemID: UUID, positionMs: Int)
        case playbackEnded(itemID: UUID, positionMs: Int)
        case permissionPrompted(Permission)
        case permissionAnswered(Permission, granted: Bool)

        enum Kind: String, CaseIterable, Codable, Sendable {
            case appLaunch = "app_launch"
            case appForeground = "app_foreground"
            case appBackground = "app_background"
            case screenShown = "screen_shown"
            case screenLeft = "screen_left"
            case controlTapped = "control_tapped"
            case sheetOpened = "sheet_opened"
            case sheetClosed = "sheet_closed"
            case playbackStarted = "playback_started"
            case playbackPaused = "playback_paused"
            case playbackEnded = "playback_ended"
            case permissionPrompted = "permission_prompted"
            case permissionAnswered = "permission_answered"
        }

        var kind: Kind {
            switch self {
            case .appLaunch: .appLaunch
            case .appForeground: .appForeground
            case .appBackground: .appBackground
            case .screenShown: .screenShown
            case .screenLeft: .screenLeft
            case .controlTapped: .controlTapped
            case .sheetOpened: .sheetOpened
            case .sheetClosed: .sheetClosed
            case .playbackStarted: .playbackStarted
            case .playbackPaused: .playbackPaused
            case .playbackEnded: .playbackEnded
            case .permissionPrompted: .permissionPrompted
            case .permissionAnswered: .permissionAnswered
            }
        }
    }

    /// One request: its route template (`/v2/entries/:id`), never the URL.
    /// Numbers are clamped to the door's ranges on the way in, so one odd
    /// value can never make the door refuse a whole report.
    struct Request: Codable, Equatable, Sendable {
        let method: Backend.Method
        let route: Route
        /// 0 when nothing came back; 0...599.
        let status: Int
        let code: ErrorCode?
        /// 0...86,400,000 (a day).
        let ms: Int
        /// Absent means 0 (DG.1); 0...20. Omitted until the drainer (PL2.2b) counts them.
        let retries: Int?
        /// Omitted until the door kit signals replays.
        let idempotency: Idempotency?

        init(method: Backend.Method, route: Route, status: Int, code: ErrorCode? = nil, ms: Int, retries: Int? = nil, idempotency: Idempotency? = nil) {
            self.method = method
            self.route = route
            self.status = Limits.status.clamp(status)
            self.code = code
            self.ms = Limits.ms.clamp(ms)
            self.retries = retries.map(Limits.retries.clamp)
            self.idempotency = idempotency
        }
    }

    /// The door's ranges (DG.1's `schema.ts`).
    enum Limits {
        static let status = 0 ... 599
        static let ms = 0 ... 86_400_000
        static let retries = 0 ... 20
    }

    /// A failure a screen was told about; `screen` is nil for one in the background.
    struct Failure: Codable, Equatable, Sendable {
        var code: FailureKind
        var screen: Screen?

        init(code: FailureKind, screen: Screen? = nil) {
            self.code = code
            self.screen = screen
        }
    }

    struct Crash: Codable, Equatable, Sendable {
        var kind: CrashKind

        init(kind: CrashKind) {
            self.kind = kind
        }
    }

    /// Anything the recorder keeps. Each case goes to its own ring.
    enum Record: Equatable, Sendable {
        case event(Event)
        case request(Request)
        case failure(Failure)
        case crash(Crash)

        var ring: Ring {
            switch self {
            case .event: .events
            case .request: .network
            case .failure: .failures
            case .crash: .crashes
            }
        }
    }

    /// The four parts of a report that are lists, each with the most rows the
    /// server accepts (DG.1's schema). The recorder keeps at most `cap` rows
    /// of each, so a bundle built from the rings can never be refused for
    /// size, and a busy kind (requests) never pushes out a rare one (crashes).
    enum Ring: String, CaseIterable, Codable, Sendable {
        case events, network, failures, crashes

        var cap: Int {
            switch self {
            case .events, .network: 2000
            case .failures: 500
            case .crashes: 100
            }
        }
    }

    /// A record with when it happened, in the report's shape: `t` beside the
    /// record's own fields.
    struct Stamped<Body: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
        var at: Date
        var body: Body

        init(at: Date, body: Body) {
            self.at = at
            self.body = body
        }

        private enum CodingKeys: String, CodingKey {
            case at = "t"
        }

        init(from decoder: any Decoder) throws {
            at = try decoder.container(keyedBy: CodingKeys.self).decode(Date.self, forKey: .at)
            body = try Body(from: decoder)
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(at, forKey: .at)
            try body.encode(to: encoder)
        }
    }
}

extension Platform.Diagnostics.Event: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind, screen, control, sheet, itemId, positionMs, permission, granted
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(Kind.self, forKey: .kind)
        switch kind {
        case .appLaunch: self = .appLaunch
        case .appForeground: self = .appForeground
        case .appBackground: self = .appBackground
        case .screenShown, .screenLeft:
            let screen = try container.decode(Platform.Diagnostics.Screen.self, forKey: .screen)
            self = kind == .screenShown ? .screenShown(screen) : .screenLeft(screen)
        case .controlTapped:
            self = try .controlTapped(
                container.decode(Platform.Diagnostics.Control.self, forKey: .control),
                on: container.decode(Platform.Diagnostics.Screen.self, forKey: .screen)
            )
        case .sheetOpened, .sheetClosed:
            let sheet = try container.decode(Platform.Diagnostics.Sheet.self, forKey: .sheet)
            self = kind == .sheetOpened ? .sheetOpened(sheet) : .sheetClosed(sheet)
        case .playbackStarted, .playbackPaused, .playbackEnded:
            self = try Self.playback(kind, from: container)
        case .permissionPrompted, .permissionAnswered:
            self = try Self.permission(kind, from: container)
        }
    }

    /// `kind` is one of the three playback kinds; the caller's switch guarantees it.
    private static func playback(_ kind: Kind, from container: KeyedDecodingContainer<CodingKeys>) throws -> Self {
        let itemID = try container.decode(UUID.self, forKey: .itemId)
        let positionMs = try container.decode(Int.self, forKey: .positionMs)
        switch kind {
        case .playbackPaused: return .playbackPaused(itemID: itemID, positionMs: positionMs)
        case .playbackEnded: return .playbackEnded(itemID: itemID, positionMs: positionMs)
        default: return .playbackStarted(itemID: itemID, positionMs: positionMs)
        }
    }

    /// `kind` is one of the two permission kinds; the caller's switch guarantees it.
    private static func permission(_ kind: Kind, from container: KeyedDecodingContainer<CodingKeys>) throws -> Self {
        let permission = try container.decode(Platform.Diagnostics.Permission.self, forKey: .permission)
        if kind == .permissionPrompted {
            return .permissionPrompted(permission)
        }
        return try .permissionAnswered(permission, granted: container.decode(Bool.self, forKey: .granted))
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        switch self {
        case .appLaunch, .appForeground, .appBackground:
            break
        case let .screenShown(screen), let .screenLeft(screen):
            try container.encode(screen, forKey: .screen)
        case let .controlTapped(control, screen):
            try container.encode(control, forKey: .control)
            try container.encode(screen, forKey: .screen)
        case let .sheetOpened(sheet), let .sheetClosed(sheet):
            try container.encode(sheet, forKey: .sheet)
        case let .playbackStarted(itemID, positionMs), let .playbackPaused(itemID, positionMs), let .playbackEnded(itemID, positionMs):
            try container.encode(itemID.uuidString.lowercased(), forKey: .itemId)
            try container.encode(Platform.Diagnostics.Limits.ms.clamp(positionMs), forKey: .positionMs)
        case let .permissionPrompted(permission):
            try container.encode(permission, forKey: .permission)
        case let .permissionAnswered(permission, granted):
            try container.encode(permission, forKey: .permission)
            try container.encode(granted, forKey: .granted)
        }
    }
}

/// The report writes a request's method as the contract spells it.
extension Backend.Method: Codable {}

extension Flows.Failure.Kind {
    /// The failure as a report names it.
    var diagnosticsKind: Platform.Diagnostics.FailureKind {
        switch self {
        // the report's list has one word for both: no answer came back
        case .network, .unreachable: .network
        case .server: .server
        case .notFound: .notFound
        case .rateLimited: .rateLimited
        case .spendLimited: .spendLimited
        case .updateRequired: .updateRequired
        // the report's closed list of failure kinds has no word for it yet (backend ids.ts); the request's own
        // record carries the code
        case .subscriptionRequired: .unknown
        case .signedOut: .signedOut
        case .inviteRequired: .inviteRequired
        case .suspended: .suspended
        case .invalidCredentials: .invalidCredentials
        case .inviteInvalid: .inviteInvalid
        case .inviteUsed: .inviteUsed
        case .inviteExpired: .inviteExpired
        case .invalid, .tooLong: .invalid
        case .unknown: .unknown
        }
    }
}

extension Backend.Failure.Kind {
    /// The contract code behind a backend failure; nil for a failure on the
    /// phone's side (offline, timed out, decoding, transport) and for a code
    /// outside the contract's list.
    var diagnosticsCode: Platform.Diagnostics.ErrorCode? {
        switch self {
        case .invalidRequest: .invalidRequest
        case .invalidCredentials: .invalidCredentials
        case .unauthenticated: .unauthenticated
        case .sessionRevoked: .sessionRevoked
        case .inviteRequired: .inviteRequired
        case .suspended: .suspended
        case .notFound: .notFound
        case .idempotencyMismatch: .idempotencyMismatch
        case .updateRequired: .updateRequired
        case .rateLimited: .rateLimited
        case .spendLimited: .spendLimited
        case .subscriptionRequired: .subscriptionRequired
        case .upstreamTimeout: .upstreamTimeout
        case .upstreamUnavailable: .upstreamUnavailable
        case .internal: .internal
        case .inviteInvalid: .inviteInvalid
        case .inviteUsed: .inviteUsed
        case .inviteExpired: .inviteExpired
        case .unknown(code: Platform.Diagnostics.ErrorCode.accountDeleted.rawValue): .accountDeleted
        case .offline, .timedOut, .decoding, .transport, .unknown: nil
        }
    }
}

extension ClosedRange<Int> {
    /// `value` pulled into the range.
    func clamp(_ value: Int) -> Int {
        Swift.min(Swift.max(value, lowerBound), upperBound)
    }
}
