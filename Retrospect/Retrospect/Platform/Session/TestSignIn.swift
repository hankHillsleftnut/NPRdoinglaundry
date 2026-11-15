//
//  TestSignIn.swift
//  B.test-signin (change 32): a test-only sign-in, so an agent can run a debug build signed in on the
//  simulator. The WHOLE file is inside `#if DEBUG`: a Release build (TestFlight, the App Store) compiles
//  none of it, so there is no flag to flip and nothing to find in the binary
//  (scripts/check-test-signin-debug-only.mjs proves both, from the source and from a built Release app).
//
//  How it is asked for, on a debug build only:
//      launch argument  -TestSignIn [key]        (or the environment variable RETRO_TEST_SIGNIN=1)
//      environment      RETRO_TEST_SIGNIN_SECRET  the server's shared secret, from the untracked local file
//      environment      RETRO_TEST_SIGNIN_KEY     which test account (optional; default "agent"; the server opens only
//                                                 the accounts on its list: agent, fresh, day-one, month, new-user)
//  scripts/test-signin/launch.sh reads the untracked file and passes these to the simulator; nothing secret
//  is ever compiled in, stored by the app, or logged.
//
//  What it does: asks the test door (`Backend.TestSignInDoor`; a door that exists only when the server has TEST_SIGNIN_SECRET set,
//  and reaches `dev-test-user:` accounts only), then hands the answer to the same installer Sign in with
//  Apple uses. From there the session is an ordinary one.
//
#if DEBUG
import Foundation
import os

extension Session {
    @MainActor
    enum TestSignIn {
        static let flag = "-TestSignIn"
        static let switchVariable = "RETRO_TEST_SIGNIN"
        static let secretVariable = "RETRO_TEST_SIGNIN_SECRET"
        static let keyVariable = "RETRO_TEST_SIGNIN_KEY"
        static let defaultKey = "agent"
        /// The server's own lower bound: a shorter value can't be the secret, so it is never sent.
        static let shortestSecret = 32

        /// What a launch asked for. Never printed: `description` hides the secret.
        struct Request: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
            let secret: String
            let key: String

            var description: String {
                "TestSignIn.Request(key: \(key), secret: <hidden>)"
            }

            var debugDescription: String {
                description
            }
        }

        enum Problem: Error, Equatable, Sendable {
            /// Asked for, but no usable secret in the environment: nothing is sent.
            case noSecret
            /// The key isn't 1–32 lowercase letters, digits or dashes: nothing is sent.
            case badKey
            /// The session could not be read (a locked phone): nothing is sent.
            case sessionUnreadable
            /// Nothing came back.
            case noAnswer
            /// The server answered with this status (401: wrong secret or the door is off; 429: too many tries).
            case refused(status: Int)
            case unreadableAnswer
            case notSaved

            init(_ door: Backend.TestSignInDoor.Problem) {
                switch door {
                case .noAnswer: self = .noAnswer
                case let .refused(status): self = .refused(status: status)
                case .unreadableAnswer: self = .unreadableAnswer
                }
            }
        }

        enum Outcome: Equatable, Sendable {
            /// The launch didn't ask: the app runs exactly as it would without this file.
            case notAsked
            /// Someone is already signed in on this simulator: left alone.
            case alreadySignedIn
            case signedIn(access: AccessState)
            case failed(Problem)
        }

        /// What this launch asks for; nil (the usual case) when it asks for nothing.
        static func request(arguments: [String], environment: [String: String]) -> Result<Request, Problem>? {
            let flagIndex = arguments.lastIndex(of: flag)
            guard flagIndex != nil || environment[switchVariable] == "1" else { return nil }
            var key = environment[keyVariable] ?? defaultKey
            if let flagIndex, arguments.indices.contains(flagIndex + 1), !arguments[flagIndex + 1].hasPrefix("-") {
                key = arguments[flagIndex + 1]
            }
            guard isKey(key) else { return .failure(.badKey) }
            guard let secret = environment[secretVariable], secret.count >= shortestSecret else { return .failure(.noSecret) }
            return .success(Request(secret: secret, key: key))
        }

        /// The server's rule for a key (`^[a-z0-9-]{1,32}$`), checked here so a bad one never leaves the Mac.
        static func isKey(_ key: String) -> Bool {
            (1 ... 32).contains(key.count) && key.unicodeScalars.allSatisfy { scalar in
                (scalar.value >= 0x61 && scalar.value <= 0x7A) || (scalar.value >= 0x30 && scalar.value <= 0x39) || scalar == "-"
            }
        }

        /// The app's one hook (the new root's `.task`): does nothing unless the launch asked.
        static func runIfAsked(on platform: Platform.AppEnvironment) async -> Outcome {
            let process = ProcessInfo.processInfo
            guard let asked = request(arguments: process.arguments, environment: process.environment) else { return .notAsked }
            let baseURL = platform.configuration.baseURL
            let outcome = await run(
                asked,
                ask: { await Backend.TestSignInDoor.ask(secret: $0.secret, key: $0.key, baseURL: baseURL, session: .ephemeralForTestSignIn) },
                installer: platform.session,
                state: { platform.sessionState }
            )
            record(outcome)
            return outcome
        }

        /// The sign-in itself, with everything it touches passed in (the tests' seam).
        static func run(
            _ asked: Result<Request, Problem>,
            ask: @Sendable (Request) async -> Result<Backend.AuthResponse, Backend.TestSignInDoor.Problem>,
            installer: any Installing,
            state: @MainActor () -> Session.State?,
            pause: @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
        ) async -> Outcome {
            let request: Request
            switch asked {
            case let .success(value): request = value
            case let .failure(problem): return .failed(problem)
            }
            switch await firstState(state, pause: pause) {
            case .signedIn: return .alreadySignedIn
            case .locked, nil: return .failed(.sessionUnreadable)
            case .signedOut: break
            }
            let response: Backend.AuthResponse
            switch await ask(request) {
            case let .success(value): response = value
            case let .failure(problem): return .failed(Problem(problem))
            }
            do {
                try await installer.install(Credentials(
                    accessToken: response.accessToken,
                    accessTokenExpiresAt: response.accessTokenExpiresAt,
                    refreshToken: response.refreshToken,
                    userID: response.user.id,
                    access: response.access.state,
                    firstName: response.user.firstName,
                    provider: .unknown,
                    appleUserID: nil
                ))
            } catch {
                return .failed(.notSaved)
            }
            return .signedIn(access: response.access.state)
        }

        /// The session reads the Keychain first: its first answer, waited for a few seconds at most.
        private static func firstState(_ state: @MainActor () -> Session.State?, pause: @Sendable (Duration) async -> Void) async -> Session.State? {
            var waited = 0
            while state() == nil, waited < 50 {
                await pause(.milliseconds(100))
                waited += 1
            }
            return state()
        }

        /// One fixed line per outcome, so an agent can read what happened in Console. Never the secret, a token or an id.
        private static func record(_ outcome: Outcome) {
            let logger = Logger(subsystem: "com.shauryanarang.Retrospect", category: "test-signin")
            switch outcome {
            case .notAsked: break
            case .alreadySignedIn: logger.info("test sign-in: already signed in, left alone")
            case .signedIn: logger.info("test sign-in: signed in")
            case .failed(.noSecret): logger.error("test sign-in: asked for, but RETRO_TEST_SIGNIN_SECRET is missing or too short; nothing sent")
            case .failed(.badKey): logger.error("test sign-in: the account key isn't 1-32 lowercase letters, digits or dashes; nothing sent")
            case .failed(.sessionUnreadable): logger.error("test sign-in: the session could not be read; nothing sent")
            case .failed(.noAnswer): logger.error("test sign-in: no answer from the server")
            case let .failed(.refused(status)): logger.error("test sign-in: the server answered \(status)")
            case .failed(.unreadableAnswer): logger.error("test sign-in: the server's answer could not be read")
            case .failed(.notSaved): logger.error("test sign-in: the session could not be saved")
            }
        }
    }
}
#endif
