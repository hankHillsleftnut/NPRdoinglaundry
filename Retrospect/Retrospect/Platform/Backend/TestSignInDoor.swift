//
//  TestSignInDoor.swift
//  B.test-signin (change 32): the one request of the test-only sign-in, `POST /v2/auth/test`. The WHOLE file
//  is inside `#if DEBUG`: a Release build has no such request. It is not a `Backend.Endpoint` on purpose: a
//  `PathTemplate` case would put the path in every build, and this one must exist in debug builds only.
//  (scripts/check-new-backend-only.mjs names this file as the one place the path is written;
//  scripts/check-test-signin-debug-only.mjs fails if any of it leaves `#if DEBUG`.)
//
#if DEBUG
import Foundation

extension Backend {
    enum TestSignInDoor {
        enum Problem: Error, Equatable, Sendable {
            /// Nothing came back.
            case noAnswer
            /// The server answered with this status (401: wrong secret, or the door is off; 429: too many tries).
            case refused(status: Int)
            case unreadableAnswer
        }

        private struct Body: Encodable {
            let secret: String
            let key: String
        }

        /// A sleeping server takes about 40 s to start (measured 14 Nov), so this waits longer than a normal door.
        static let timeout: TimeInterval = 60

        static func request(secret: String, key: String, baseURL: URL) -> URLRequest {
            var call = URLRequest(url: baseURL.appending(path: "/v2/auth/test"))
            call.httpMethod = "POST"
            call.timeoutInterval = timeout
            call.cachePolicy = .reloadIgnoringLocalCacheData
            call.setValue("application/json", forHTTPHeaderField: "Content-Type")
            call.setValue("application/json", forHTTPHeaderField: "Accept")
            call.httpBody = try? JSONEncoder().encode(Body(secret: secret, key: key))
            return call
        }

        /// Asks for a test account's session. The secret travels only in the body, only to `baseURL`.
        static func ask(secret: String, key: String, baseURL: URL, session: URLSession) async -> Result<AuthResponse, Problem> {
            let call = request(secret: secret, key: key, baseURL: baseURL)
            guard let (data, answer) = try? await session.data(for: call), let http = answer as? HTTPURLResponse else {
                return .failure(.noAnswer)
            }
            guard http.statusCode == 200 else { return .failure(.refused(status: http.statusCode)) }
            guard let envelope = try? Coding.decoder.decode(Envelope<AuthResponse>.self, from: data) else {
                return .failure(.unreadableAnswer)
            }
            return .success(envelope.data)
        }
    }
}

extension URLSession {
    /// No cache, no cookies, nothing kept: the secret and the answer live only for the call.
    static var ephemeralForTestSignIn: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }
}
#endif
