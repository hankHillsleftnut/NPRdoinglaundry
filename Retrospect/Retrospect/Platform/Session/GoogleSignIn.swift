import AuthenticationServices
import CryptoKit
import Foundation
import OSLog
import UIKit

extension Session {
    /// One build setting supplies both the OAuth id and its reversed callback scheme.
    /// Accepts a full client id or the part before `.apps.googleusercontent.com`.
    /// Unset (including an unexpanded build setting) keeps the live button hidden.
    struct GoogleConfiguration: Sendable {
        let clientID: String
        let callbackScheme: String

        init?(clientIDPrefix: String) {
            let setting = clientIDPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
            let suffix = ".apps.googleusercontent.com"
            let prefix = setting.hasSuffix(suffix) ? String(setting.dropLast(suffix.count)) : setting
            guard !prefix.isEmpty, prefix.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return nil }
            clientID = prefix + ".apps.googleusercontent.com"
            callbackScheme = "com.googleusercontent.apps." + prefix
        }

        static func read(from bundle: Bundle = .main) -> Self? {
            Self(clientIDPrefix: bundle.object(forInfoDictionaryKey: "GoogleSignInClientIDPrefix") as? String ?? "")
        }

        var redirectURI: String {
            callbackScheme + ":/oauthredirect"
        }
    }

    enum GoogleAuthorization: Sendable, Equatable {
        case success(idToken: String)
        case cancelled
        case failed
    }

    @MainActor
    protocol GoogleAuthorizing: AnyObject {
        func run(nonceHash: String) async -> GoogleAuthorization
    }

    enum GoogleOAuthError: Error {
        case invalidCallback, invalidResponse, unavailable
    }

    /// One attempt owns fresh state and a PKCE verifier. Neither is reused on retry.
    struct GoogleOAuthAttempt {
        let configuration: GoogleConfiguration
        let state: String
        let verifier: String
        let authorizationURL: URL

        init(configuration: GoogleConfiguration, nonceHash: String) throws {
            self.configuration = configuration
            state = try Nonce.make().raw
            verifier = try Nonce.make().raw
            let challenge = Nonce.base64URL(Array(SHA256.hash(data: Data(verifier.utf8))))
            var url = URLComponents()
            url.scheme = "https"
            url.host = "accounts.google.com"
            url.path = "/o/oauth2/v2/auth"
            url.queryItems = [
                URLQueryItem(name: "client_id", value: configuration.clientID),
                URLQueryItem(name: "redirect_uri", value: configuration.redirectURI),
                URLQueryItem(name: "response_type", value: "code"),
                URLQueryItem(name: "scope", value: "openid email profile"),
                URLQueryItem(name: "nonce", value: nonceHash),
                URLQueryItem(name: "state", value: state),
                URLQueryItem(name: "code_challenge", value: challenge),
                URLQueryItem(name: "code_challenge_method", value: "S256"),
            ]
            guard let authorizationURL = url.url else { throw GoogleOAuthError.unavailable }
            self.authorizationURL = authorizationURL
        }

        func code(from callback: URL) throws -> String {
            guard let url = URLComponents(url: callback, resolvingAgainstBaseURL: false),
                  url.scheme == configuration.callbackScheme, url.host == nil,
                  url.path == "/oauthredirect", url.fragment == nil
            else { throw GoogleOAuthError.invalidCallback }
            func values(_ name: String) -> [String] {
                (url.queryItems ?? []).filter { $0.name == name }.map { $0.value ?? "" }
            }
            guard values("state") == [state] else { throw GoogleOAuthError.invalidCallback }
            if values("error") == ["access_denied"] {
                throw SignInError.cancelled
            }
            guard values("error").isEmpty, values("code").count == 1,
                  let code = values("code").first, !code.isEmpty
            else { throw GoogleOAuthError.invalidCallback }
            return code
        }
    }

    /// Google's browser sheet and public-client token exchange; no SDK or client secret.
    @MainActor
    final class SystemGoogleAuthorization: NSObject, GoogleAuthorizing, ASWebAuthenticationPresentationContextProviding {
        private static let logger = Logger(subsystem: "com.retrospect", category: "GoogleSignIn")
        private let configuration: GoogleConfiguration
        private let exchange: Backend.GoogleTokenExchange
        private var sheet: ASWebAuthenticationSession?
        private var waiting: CheckedContinuation<URL, any Error>?

        init(configuration: GoogleConfiguration, exchange: Backend.GoogleTokenExchange = .init()) {
            self.configuration = configuration
            self.exchange = exchange
        }

        func run(nonceHash: String) async -> GoogleAuthorization {
            guard sheet == nil else { return .failed }
            do {
                let attempt = try GoogleOAuthAttempt(configuration: configuration, nonceHash: nonceHash)
                let callback = try await open(attempt.authorizationURL)
                let code = try attempt.code(from: callback)
                try Task.checkCancellation()
                let token = try await exchange.idToken(for: attempt, code: code)
                return .success(idToken: token)
            } catch is CancellationError {
                return .cancelled
            } catch SignInError.cancelled {
                return .cancelled
            } catch {
                let error = error as NSError
                if error.domain == ASWebAuthenticationSessionError.errorDomain,
                   error.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                    return .cancelled
                }
                Self.logger.error("google_authorization_failed")
                return .failed
            }
        }

        private func open(_ url: URL) async throws -> URL {
            try await withTaskCancellationHandler {
                try Task.checkCancellation()
                return try await withCheckedThrowingContinuation { continuation in
                    waiting = continuation
                    let sheet = ASWebAuthenticationSession(url: url, callbackURLScheme: configuration.callbackScheme) { [weak self] callback, error in
                        Task { @MainActor in
                            if let error {
                                self?.finish(.failure(error))
                            } else if let callback {
                                self?.finish(.success(callback))
                            } else {
                                self?.finish(.failure(GoogleOAuthError.invalidCallback))
                            }
                        }
                    }
                    sheet.presentationContextProvider = self
                    self.sheet = sheet
                    if !sheet.start() {
                        finish(.failure(GoogleOAuthError.unavailable))
                    }
                }
            } onCancel: {
                Task { @MainActor [weak self] in
                    self?.sheet?.cancel()
                    self?.finish(.failure(CancellationError()))
                }
            }
        }

        private func finish(_ result: Result<URL, any Error>) {
            let continuation = waiting
            waiting = nil
            sheet = nil
            continuation?.resume(with: result)
        }

        func presentationAnchor(for _: ASWebAuthenticationSession) -> ASPresentationAnchor {
            let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            return windows.first(where: \.isKeyWindow) ?? windows.first ?? ASPresentationAnchor()
        }
    }

    /// The backend alone verifies identity; the same installer as Apple saves the session.
    @MainActor
    final class GoogleSignIn {
        private let client: Backend.Client
        private let installer: any Installing
        private let authorization: any GoogleAuthorizing
        private let log: any Platform.LogSink
        private let wake: ServerWake?
        private let pause: @Sendable (Duration) async throws -> Void
        private let makeNonce: @Sendable () throws -> Nonce

        init(
            client: Backend.Client,
            installer: any Installing,
            authorization: any GoogleAuthorizing,
            log: any Platform.LogSink = Platform.Log.Recorder(),
            wake: ServerWake? = nil,
            pause: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
            makeNonce: @escaping @Sendable () throws -> Nonce = { try Nonce.make() }
        ) {
            self.client = client
            self.installer = installer
            self.authorization = authorization
            self.log = log
            self.wake = wake
            self.pause = pause
            self.makeNonce = makeNonce
        }

        func run() async throws -> SignInOutcome {
            // the sheet is opening: wake the server now, as Apple's door does (B.signin-retry)
            wake?.start()
            let nonce = try makeNonce()
            let idToken: String
            switch await authorization.run(nonceHash: nonce.hashed) {
            case let .success(token): idToken = token
            case .cancelled: throw SignInError.cancelled
            case .failed: throw GoogleOAuthError.invalidResponse
            }
            try Task.checkCancellation()
            let sender = SignInSend(client: client, provider: .google, wake: wake, log: log, pause: pause)
            let response = try await sender.send(Backend.Endpoints.GoogleSignIn(Backend.GoogleSignInBody(idToken: idToken, rawNonce: nonce.raw)))
            try await installer.install(Credentials(
                accessToken: response.accessToken, accessTokenExpiresAt: response.accessTokenExpiresAt,
                refreshToken: response.refreshToken, userID: response.user.id, access: response.access.state,
                firstName: response.user.firstName, provider: .google, appleUserID: nil
            ))
            return SignInOutcome(
                userID: response.user.id,
                firstName: response.user.firstName,
                isNew: response.user.isNew,
                access: response.access.state
            )
        }
    }
}
