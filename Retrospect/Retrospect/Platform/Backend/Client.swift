import Foundation

extension Backend {
    /// Gives the client an access token, and a new one after a 401. The session
    /// (PL1.5) implements it; until then tests and previews pass their own.
    protocol TokenProviding: Sendable {
        func accessToken() async throws -> String
        func refreshAfterUnauthorized(failedToken: String) async throws -> String
    }

    /// The one way new code talks to the `/v2` doors.
    ///
    /// `send` throws only `Backend.Failure`, with one exception: if the calling
    /// task is cancelled it throws `CancellationError`, so a cancelled caller
    /// stops instead of treating it as a failed request.
    ///
    /// Offline, it fails at once without sending. Otherwise it sends up to the
    /// endpoint's `retry` attempts, waiting a jittered backoff on the injected
    /// clock between them, and gives up with `.offline` if the phone has gone
    /// offline by then. A keyed write resends the same request, key included;
    /// a write without a key is sent once, whatever its endpoint says.
    actor Client: Sending {
        private let configuration: Configuration
        private let session: URLSession
        private let tokens: any TokenProviding
        private let reachability: any Reachability
        private let clock: any Clock<Duration>
        private let jitter: @Sendable (Duration) -> Duration
        private let log: any Platform.LogSink
        private let diagnostics: (any Platform.Diagnostics.Sink)?
        private let timeZone: @Sendable () -> TimeZone
        private let languages: @Sendable () -> [String]
        /// Called on every `update_required` answer (PL1.6's version floor).
        private let onUpdateRequired: @Sendable () -> Void

        init(
            configuration: Configuration,
            session: URLSession = Client.makeSession(),
            tokens: any TokenProviding,
            reachability: any Reachability,
            clock: any Clock<Duration> = ContinuousClock(),
            jitter: @escaping @Sendable (Duration) -> Duration = Client.randomJitter,
            log: any Platform.LogSink,
            diagnostics: (any Platform.Diagnostics.Sink)? = nil,
            timeZone: @escaping @Sendable () -> TimeZone = { .current },
            languages: @escaping @Sendable () -> [String] = { Locale.preferredLanguages },
            onUpdateRequired: @escaping @Sendable () -> Void = {}
        ) {
            self.configuration = configuration
            self.session = session
            self.tokens = tokens
            self.reachability = reachability
            self.clock = clock
            self.jitter = jitter
            self.log = log
            self.diagnostics = diagnostics
            self.timeZone = timeZone
            self.languages = languages
            self.onUpdateRequired = onUpdateRequired
        }

        /// Its own ephemeral session: no shared cookies or cache, no waiting for
        /// a connection (the outbox decides when to try again), never a cached answer.
        static func makeSession() -> URLSession {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.waitsForConnectivity = false
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.urlCache = nil
            configuration.httpCookieStorage = nil
            return URLSession(configuration: configuration)
        }

        /// The most any one send may take, whatever the endpoint asks for.
        static let longestTimeout: Duration = .seconds(60)
        /// The least: a sub-second timeout would fail every real send.
        static let shortestTimeout: Duration = .seconds(1)

        /// A duration between zero and `ceiling`, uniformly (full jitter).
        static let randomJitter: @Sendable (Duration) -> Duration = { ceiling in
            var generator = SystemRandomNumberGenerator()
            return fullJitter(ceiling, using: &generator)
        }

        /// Full jitter drawn from `generator` (tests pass a seeded one).
        static func fullJitter(_ ceiling: Duration, using generator: inout some RandomNumberGenerator) -> Duration {
            ceiling * Double.random(in: 0 ... 1, using: &generator)
        }

        /// A 401 on an authenticated door is answered once: the session
        /// refreshes (single flight, PL1.5), the request is rebuilt with the
        /// new token and sent again. A second 401 is `.unauthenticated`. Public
        /// doors never refresh.
        func send<E: Endpoint>(_ endpoint: E) async throws -> E.Response {
            // Read before anything waits: a sign-out while this request is out drops its rows (DG.4.live).
            let generation = diagnostics?.generation ?? 0
            guard await reachability.isOnline else { throw Failure(.offline) }
            let token = endpoint.requiresAuth ? try await accessToken() : nil
            do {
                return try await perform(endpoint, token: token, generation: generation)
            } catch let failure as Failure where failure.kind == .unauthenticated && token != nil {
                let fresh = try await refreshedToken(failedToken: token ?? "")
                log.record(.requestReplayed(path: endpoint.path))
                return try await perform(endpoint, token: fresh, generation: generation)
            }
        }

        /// Sends with a token the caller already holds (the account deletion's, got under its hold): no token is fetched
        /// here and a 401 is not answered with a refresh, so every failure is the server's answer or the network's.
        func send<E: Endpoint>(_ endpoint: E, token: String) async throws -> E.Response {
            let generation = diagnostics?.generation ?? 0
            guard await reachability.isOnline else { throw Failure(.offline) }
            return try await perform(endpoint, token: token, generation: generation)
        }

        /// One send with its retry policy, as `token` allows.
        private func perform<E: Endpoint>(_ endpoint: E, token: String?, generation: Int) async throws -> E.Response {
            let request = try request(for: endpoint, token: token)
            let policy = RetryPolicy.effective(endpoint.retry, method: endpoint.method, hasIdempotencyKey: endpoint.idempotencyKey != nil)
            var attempt = 1
            while true {
                do {
                    return try await sendOnce(endpoint, request: request, generation: generation)
                } catch let failure as Failure {
                    guard let delay = policy.retryDelay(after: failure, attempt: attempt, jitter: jitter) else {
                        throw await givenUp(failure)
                    }
                    try await clock.sleep(for: delay)
                    guard await reachability.isOnline else { throw Failure(.offline) }
                    attempt += 1
                }
            }
        }

        /// The last word on a send that got no answer. The error can arrive before the path monitor has heard that the
        /// connection dropped, so reachability is asked once more: a phone with no connection is offline, not a silent
        /// server (DS-001). Earlier attempts get the same check after their backoff.
        private func givenUp(_ failure: Failure) async -> Failure {
            switch failure.kind {
            case .transport, .timedOut:
                if await reachability.isOnline {
                    return failure
                }
                return Failure(.offline)
            default:
                return failure
            }
        }

        /// One attempt: sent, decoded, and recorded for diagnostics whatever
        /// happens (a retried request records one row per attempt).
        private func sendOnce<E: Endpoint>(_ endpoint: E, request: URLRequest, generation: Int) async throws -> E.Response {
            switch await load(request, path: endpoint.path) {
            case let .failed(error, ms):
                if error is Failure {
                    record(endpoint, status: 0, ms: ms, code: nil, generation: generation)
                }
                throw error
            case let .answered(data, status, ms):
                do {
                    let response = try decode(E.Response.self, from: data, status: status, path: endpoint.path)
                    record(endpoint, status: status, ms: ms, code: nil, generation: generation)
                    return response
                } catch let failure as Failure {
                    record(endpoint, status: status, ms: ms, code: failure.kind.diagnosticsCode, generation: generation)
                    throw failure
                }
            }
        }

        /// The most rows waiting for the recorder; past it a row is dropped (and logged as a count), never waited for.
        static let recordsWaitingCap = 256
        /// The rows handed to the recorder, one after another, in the order the attempts ended.
        private var recording: Task<Void, Never>?
        private var recordsWaiting = 0

        /// The request's diagnostics row (DG.4): the route template, status,
        /// time and the contract code if the door sent one. Never the URL, the
        /// body or the message. It never makes the caller wait: the row goes to
        /// the recorder (disk work) behind the ones before it, and the answer
        /// returns at once.
        private func record(_ endpoint: some Endpoint, status: Int, ms: Int, code: Platform.Diagnostics.ErrorCode?, generation: Int) {
            // The public preview and the account door aren't routes a report may name (`unrecordedPaths`).
            guard let diagnostics, !Backend.unrecordedPaths.contains(endpoint.path) else { return }
            guard recordsWaiting < Self.recordsWaitingCap else {
                log.record(.diagnosticsWriteFailed)
                return
            }
            let row = Platform.Diagnostics.Record.request(Platform.Diagnostics.Request(
                method: endpoint.method, route: Platform.Diagnostics.Route(endpoint.path), status: status, code: code, ms: ms
            ))
            recordsWaiting += 1
            let previous = recording
            recording = Task {
                await previous?.value
                await diagnostics.record(row, startedIn: generation)
                recordLanded()
            }
        }

        private func recordLanded() {
            recordsWaiting -= 1
        }

        /// Waits until every row handed over so far has reached the recorder. For tests.
        func recordsSettled() async {
            await recording?.value
        }

        // MARK: Building the request

        /// The URL request for `endpoint`: its filled-in path, query, headers and body.
        func request(for endpoint: some Endpoint, token: String?) throws -> URLRequest {
            let path = try Self.fill(endpoint.path.rawValue, with: endpoint.pathParameters)
            guard var components = URLComponents(url: configuration.baseURL, resolvingAgainstBaseURL: false) else {
                throw Failure(.invalidRequest)
            }
            components.percentEncodedPath = path
            components.queryItems = endpoint.query.isEmpty ? nil : endpoint.query
            guard let url = components.url else { throw Failure(.invalidRequest) }

            var request = URLRequest(url: url)
            request.httpMethod = endpoint.method.rawValue
            request.timeoutInterval = TimeInterval(min(max(endpoint.timeout, Self.shortestTimeout), Self.longestTimeout).components.seconds)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue(configuration.appVersion, forHTTPHeaderField: "X-App-Version")
            request.setValue(timeZone().identifier, forHTTPHeaderField: "X-Time-Zone")
            request.setValue(Self.acceptLanguage(languages()), forHTTPHeaderField: "Accept-Language")
            if let token {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            if let key = endpoint.idempotencyKey {
                request.setValue(key.uuidString.lowercased(), forHTTPHeaderField: "Idempotency-Key")
            }
            if let body = endpoint.body {
                do {
                    request.httpBody = try Coding.encoder.encode(body)
                } catch {
                    throw Failure(.invalidRequest)
                }
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            return request
        }

        /// `/v2/entries/:id` with `["id": "a b"]` → `/v2/entries/a%20b`. Every
        /// parameter is percent-encoded as one path segment; a missing one is a bug.
        static func fill(_ template: String, with parameters: [String: String]) throws -> String {
            let segments = try template.split(separator: "/", omittingEmptySubsequences: false).map { segment -> String in
                guard segment.hasPrefix(":") else { return String(segment) }
                guard let value = parameters[String(segment.dropFirst())],
                      let encoded = value.addingPercentEncoding(withAllowedCharacters: unreserved)
                else {
                    throw Failure(.invalidRequest)
                }
                return encoded
            }
            return segments.joined(separator: "/")
        }

        /// RFC 3986 unreserved characters: everything else in a segment is encoded.
        private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

        /// The device's languages, most preferred first, with falling weights:
        /// `en-GB, fr;q=0.9, de;q=0.8`. At most five.
        static func acceptLanguage(_ languages: [String]) -> String {
            let chosen = languages.prefix(5)
            guard !chosen.isEmpty else { return "en" }
            return chosen.enumerated().map { index, language in
                index == 0 ? language : "\(language);q=0.\(10 - index)"
            }.joined(separator: ", ")
        }

        // MARK: Sending and reading

        private func accessToken() async throws -> String {
            try await token { try await tokens.accessToken() }
        }

        private func refreshedToken(failedToken: String) async throws -> String {
            try await token { try await tokens.refreshAfterUnauthorized(failedToken: failedToken) }
        }

        /// The provider's token; its own failures pass through, anything else
        /// it throws reads as unauthenticated.
        private func token(_ fetch: () async throws -> String) async throws -> String {
            do {
                return try await fetch()
            } catch let failure as Failure {
                throw failure
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw Failure(.unauthenticated)
            }
        }

        /// What came back from one send, with the time it took.
        private enum Loaded {
            case answered(Data, status: Int, ms: Int)
            /// A `Failure`, or `CancellationError` when the caller was cancelled.
            case failed(any Error, ms: Int)
        }

        /// Sends `request` and logs it, whatever happens: the door, the status (0
        /// when nothing came back) and the time on the injected clock.
        private func load(_ request: URLRequest, path: PathTemplate) async -> Loaded {
            var outcome: Result<(Data, URLResponse), any Error> = .failure(Failure(.transport))
            let elapsed = await clock.measure {
                do {
                    outcome = try await .success(session.data(for: request))
                } catch {
                    outcome = .failure(error)
                }
            }
            let ms = Self.milliseconds(elapsed)
            switch outcome {
            case let .success((data, response as HTTPURLResponse)):
                log.record(.requestSent(path: path, status: response.statusCode, ms: ms))
                return .answered(data, status: response.statusCode, ms: ms)
            case .success:
                log.record(.requestSent(path: path, status: 0, ms: ms))
                return .failed(Failure(.transport), ms: ms)
            case let .failure(error):
                log.record(.requestSent(path: path, status: 0, ms: ms))
                return await .failed(readFailure(for: error, method: request.httpMethod), ms: ms)
            }
        }

        private func decode<Response: Decodable>(_: Response.Type, from data: Data, status: Int, path: PathTemplate) throws -> Response {
            if (200 ..< 300).contains(status), let envelope = try? Coding.decoder.decode(Envelope<Response>.self, from: data) {
                return envelope.data
            }
            if let body = try? Coding.decoder.decode(ErrorBody.self, from: data) {
                let failure = Failure(body)
                if case .unknown = failure.kind {
                    log.record(.unknownErrorCode(path: path))
                }
                throw noting(failure)
            }
            throw noting(Failure((200 ..< 300).contains(status) ? .decoding : Self.kind(status: status)))
        }

        /// A 426 reaches the version floor before it reaches the caller.
        private func noting(_ failure: Failure) -> Failure {
            if failure.kind == .updateRequired {
                onUpdateRequired()
            }
            return failure
        }

        /// A failure for an error status whose body isn't the contract's. Only
        /// statuses that mean one thing are named; any other 4xx is unknown.
        static func kind(status: Int) -> Failure.Kind {
            switch status {
            case 400: .invalidRequest
            case 401: .unauthenticated
            case 404: .notFound
            case 408: .timedOut
            case 426: .updateRequired
            case 429: .rateLimited(retryAfter: nil)
            case 502, 503: .upstreamUnavailable
            case 504: .upstreamTimeout
            case 500...: .internal
            default: .unknown(code: "http_\(status)")
            }
        }

        /// A read's dropped connection is "offline" only when the phone is: a server that hangs up mid-answer drops it
        /// too (DS-001). A write keeps `.offline`, which the outbox waits out without spending an attempt.
        private func readFailure(for error: any Error, method: String?) async -> any Error {
            guard method == Method.get.rawValue, (error as? URLError)?.code == .networkConnectionLost, await reachability.isOnline else {
                return Self.failure(for: error)
            }
            return Failure(.transport)
        }

        /// What a thrown transport error means. Cancellation stays cancellation.
        static func failure(for error: any Error) -> any Error {
            if error is Failure || error is CancellationError {
                return error
            }
            guard let urlError = error as? URLError else { return Failure(.transport) }
            switch urlError.code {
            case .cancelled: return CancellationError()
            case .timedOut: return Failure(.timedOut)
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff, .callIsActive:
                return Failure(.offline)
            default: return Failure(.transport)
            }
        }

        private static func milliseconds(_ duration: Duration) -> Int {
            let (seconds, attoseconds) = duration.components
            return Int(seconds) * 1000 + Int(attoseconds / 1_000_000_000_000_000)
        }
    }
}
