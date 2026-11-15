import Foundation

extension Backend {
    /// `GET /health`: the server's public "are you up" call (no token, no body, outside rate limits). The
    /// sign-in doors use it to wake a sleeping server while the person is still in Apple's or Google's sheet
    /// (B.signin-retry). It is not a `/v2` door, so it is not an `Endpoint`; nothing is read from the answer but its status.
    enum HealthPing {
        /// What one call came to: the HTTP status (0 when nothing came back) and how long it took.
        struct Answer: Sendable, Equatable {
            let status: Int
            let ms: Int
        }

        /// A sleeping server took 42 s to answer when measured (14 Nov), so the call is given a minute.
        static let timeout: TimeInterval = 60

        /// The call, ready to make. Its own ephemeral session: no cache, no cookies.
        static func live(baseURL: URL, session: URLSession = Client.makeSession()) -> @Sendable () async -> Answer {
            {
                var request = URLRequest(url: baseURL.appending(path: "health"))
                request.httpMethod = "GET"
                request.timeoutInterval = timeout
                request.cachePolicy = .reloadIgnoringLocalCacheData
                let clock = ContinuousClock()
                let started = clock.now
                let status = await ((try? session.data(for: request))?.1 as? HTTPURLResponse)?.statusCode ?? 0
                let (seconds, attoseconds) = (clock.now - started).components
                return Answer(status: status, ms: Int(seconds) * 1000 + Int(attoseconds / 1_000_000_000_000_000))
            }
        }
    }
}
