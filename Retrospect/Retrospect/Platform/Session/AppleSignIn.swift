import AuthenticationServices
import Foundation
import UIKit

extension Session {
    /// What a sign-in hands the screen: who signed in and where they stand.
    /// Never the tokens; those went straight to the store.
    struct SignInOutcome: Sendable, Equatable {
        let userID: String
        let firstName: String?
        let isNew: Bool
        let access: AccessState
    }

    /// Why a sign-in stopped before the server answered. Server answers are
    /// `Backend.Failure`; a save that failed is `KeychainError`.
    enum SignInError: Error, Equatable {
        /// The person dismissed Apple's sheet. The screen shows nothing.
        case cancelled
        /// `complete` without a matching `prepare`, or the nonce was already
        /// used: nothing is sent without a fresh nonce.
        case notPrepared
        /// Apple's credential had no identity token or no authorization code.
        case unreadableCredential
        /// Apple's sheet failed for another reason; the code, never its text.
        case appleFailed(code: Int)
    }

    /// What `complete` reads from Apple's credential: all the door needs.
    struct AppleCredential: Sendable, Equatable {
        /// Apple's stable id for this person and this app (`credential.user`).
        let user: String
        let identityToken: String
        let authorizationCode: String
        let givenName: String?
        let familyName: String?
        let email: String?

        /// Apple hands the name and email over once, the first time the person
        /// authorizes the app. Any of them present means this is that time.
        var isFirstAuthorization: Bool {
            givenName != nil || familyName != nil || email != nil
        }
    }

    /// The name and email Apple sends ONCE, with the Apple id they belong to, kept (in the Keychain, on this phone) from the
    /// moment Apple hands them over until a sign-in succeeds, so a failed first call does not lose them for good.
    struct KeptFirstAuthorization: Codable, Sendable, Equatable {
        let appleUser: String
        let givenName: String?
        let familyName: String?
        let email: String?
    }

    protocol FirstAuthorizationKeeping: Sendable {
        func kept() async -> KeptFirstAuthorization?
        func keep(_ value: KeptFirstAuthorization) async
        func clear() async
    }

    /// For previews and tests: kept in memory only.
    final class MemoryFirstAuthorization: FirstAuthorizationKeeping, @unchecked Sendable {
        private let lock = NSLock()
        private var value: KeptFirstAuthorization?

        init() {}

        func kept() async -> KeptFirstAuthorization? { lock.withLock { value } }
        func keep(_ value: KeptFirstAuthorization) async { lock.withLock { self.value = value } }
        func clear() async { lock.withLock { value = nil } }
    }

    /// Where a new session goes once the server has answered: saved whole,
    /// mirrored for the old screens, marked as signed in before. The session
    /// manager (PL1.5) is the app's; until it lands the store itself is.
    protocol Installing: Sendable {
        func install(_ credentials: Credentials) async throws
    }

    /// Sign in with Apple, from the button's two callbacks to a saved session.
    ///
    /// `prepare` makes a nonce for one request and puts its hash on the
    /// request; `complete` sends Apple's credential with that nonce's raw value
    /// and installs the answer. Every `prepare` makes a new nonce and every
    /// `complete` uses it up, so a token can never be sent with a stale or a
    /// missing nonce: the server would refuse it, and the next tap starts clean.
    @MainActor
    final class AppleSignIn {
        private let client: Backend.Client
        private let installer: any Installing
        private let log: any Platform.LogSink
        private let makeNonce: @Sendable () throws -> Nonce
        private let keeper: (any FirstAuthorizationKeeping)?
        private let wake: ServerWake?
        private let pause: @Sendable (Duration) async throws -> Void
        private var pending: Nonce?

        init(
            client: Backend.Client,
            installer: any Installing,
            log: any Platform.LogSink,
            keeper: (any FirstAuthorizationKeeping)? = nil,
            wake: ServerWake? = nil,
            pause: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
            makeNonce: @escaping @Sendable () throws -> Nonce = { try Nonce.make() }
        ) {
            self.keeper = keeper
            self.wake = wake
            self.pause = pause
            self.client = client
            self.installer = installer
            self.log = log
            self.makeNonce = makeNonce
        }

        /// The sign-in page is up: one wake call, nothing else (no nonce, nothing about the person).
        func warm() {
            wake?.start()
        }

        /// Before Apple's sheet: wakes the server, asks for the name and email (given once) and
        /// binds the request to a new nonce. If no nonce can be made, the
        /// request goes out unbound and `complete` refuses to send its token.
        func prepare(_ request: ASAuthorizationAppleIDRequest) {
            // the sheet is opening: wake the server now, so it is up by the time Apple answers (B.signin-retry)
            wake?.start()
            request.requestedScopes = [.fullName, .email]
            do {
                let nonce = try makeNonce()
                request.nonce = nonce.hashed
                pending = nonce
            } catch let error as Nonce.RandomUnavailable {
                pending = nil
                log.record(.nonceUnavailable(status: error.status))
            } catch {
                pending = nil
                log.record(.nonceUnavailable(status: errSecInternalError))
            }
        }

        /// After Apple's sheet: the credential goes to the server with the
        /// nonce from `prepare`, and the answer is installed.
        func complete(_ result: Result<ASAuthorization, any Error>) async throws -> SignInOutcome {
            switch result {
            case let .success(authorization):
                return try await complete(credential: authorization.credential)
            case let .failure(error):
                pending = nil
                let ended = Self.signInError(for: error)
                // every way the sheet ends without a credential is logged with Apple's code (1001 is "dismissed")
                log.record(.appleSheetEnded(code: (error as NSError).code, dismissed: ended == .cancelled))
                throw ended
            }
        }

        /// The success half of `complete`, from the credential Apple returned.
        /// An unreadable credential uses the nonce up like every other exit.
        func complete(credential: any ASAuthorizationCredential) async throws -> SignInOutcome {
            let read: AppleCredential
            do {
                read = try Self.credential(from: credential)
            } catch {
                pending = nil
                throw error
            }
            return try await signIn(with: read)
        }

        /// The sign-in itself, from a credential already read out of Apple's
        /// authorization. Uses up the pending nonce whatever happens next.
        func signIn(with credential: AppleCredential) async throws -> SignInOutcome {
            guard let nonce = pending else { throw SignInError.notPrepared }
            pending = nil
            let first = await firstAuthorization(for: credential)
            let body = Backend.AppleSignInBody(
                identityToken: credential.identityToken,
                authorizationCode: credential.authorizationCode,
                rawNonce: nonce.raw,
                firstAuthorization: first.map { .init(givenName: $0.givenName, familyName: $0.familyName, email: $0.email) }
            )
            // waits for the wake, and sends once more if the first send got no real answer (`SignInSend`)
            let sender = SignInSend(client: client, provider: .apple, wake: wake, log: log, pause: pause)
            let response = try await sender.send(Backend.Endpoints.AppleSignIn(body))
            try await installer.install(Credentials(
                accessToken: response.accessToken,
                accessTokenExpiresAt: response.accessTokenExpiresAt,
                refreshToken: response.refreshToken,
                userID: response.user.id,
                access: response.access.state,
                firstName: response.user.firstName,
                provider: .apple,
                appleUserID: credential.user
            ))
            await keeper?.clear()
            log.record(.signedIn(provider: .apple, isNew: response.user.isNew))
            return SignInOutcome(
                userID: response.user.id, firstName: response.user.firstName, isNew: response.user.isNew, access: response.access.state
            )
        }

        /// What goes in the body's first-authorization part: what Apple just sent (kept first, in case this call fails),
        /// else what an earlier failed call kept for this same Apple id.
        private func firstAuthorization(for credential: AppleCredential) async -> KeptFirstAuthorization? {
            if credential.isFirstAuthorization {
                let value = KeptFirstAuthorization(
                    appleUser: credential.user, givenName: credential.givenName, familyName: credential.familyName, email: credential.email
                )
                await keeper?.keep(value)
                return value
            }
            guard let kept = await keeper?.kept(), kept.appleUser == credential.user else { return nil }
            return kept
        }

        /// Reads what the door needs out of Apple's credential. Both tokens must
        /// be there and be UTF-8, or there is nothing to send.
        static func credential(from credential: any ASAuthorizationCredential) throws -> AppleCredential {
            guard let apple = credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = apple.identityToken, let identityToken = String(data: tokenData, encoding: .utf8),
                  let codeData = apple.authorizationCode, let authorizationCode = String(data: codeData, encoding: .utf8),
                  !identityToken.isEmpty, !authorizationCode.isEmpty
            else {
                throw SignInError.unreadableCredential
            }
            return AppleCredential(
                user: apple.user,
                identityToken: identityToken,
                authorizationCode: authorizationCode,
                givenName: apple.fullName?.givenName,
                familyName: apple.fullName?.familyName,
                email: apple.email
            )
        }

        /// What Apple's error means: a dismissed sheet, or a failure by code.
        static func signInError(for error: any Error) -> SignInError {
            let nsError = error as NSError
            if nsError.domain == ASAuthorizationError.errorDomain, nsError.code == ASAuthorizationError.canceled.rawValue {
                return .cancelled
            }
            return .appleFailed(code: nsError.code)
        }
    }
}

extension Session {
    /// Asks Apple for a fresh one-time code for this app (PL3.7g.min: deleting the account always asks). Behind a
    /// protocol so tests fake Apple. Throws `SignInError.cancelled` when the person closes the sheet.
    @MainActor
    protocol AppleReauthorizing: AnyObject, Sendable {
        func freshCode() async throws -> AppleCode
    }

    /// Apple's own sheet, asking for nothing but a code (no name, no email, no nonce: the server only exchanges
    /// the code, and checks it belongs to this person's Apple account).
    @MainActor
    final class SystemAppleReauthorizer: NSObject, AppleReauthorizing, ASAuthorizationControllerDelegate,
        ASAuthorizationControllerPresentationContextProviding {
        private var waiting: CheckedContinuation<AppleCode, any Error>?
        private var controller: ASAuthorizationController?

        func freshCode() async throws -> AppleCode {
            // one sheet at a time: a second ask while one is up is refused, never a second sheet
            guard waiting == nil else { throw SignInError.appleFailed(code: ASAuthorizationError.unknown.rawValue) }
            let request = ASAuthorizationAppleIDProvider().createRequest()
            request.requestedScopes = []
            let controller = ASAuthorizationController(authorizationRequests: [request])
            controller.delegate = self
            controller.presentationContextProvider = self
            self.controller = controller
            return try await withCheckedThrowingContinuation { continuation in
                waiting = continuation
                controller.performRequests()
            }
        }

        nonisolated func authorizationController(controller _: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
            let read = Result { try Self.code(from: authorization.credential) }
            MainActor.assumeIsolated { finish(read) }
        }

        nonisolated func authorizationController(controller _: ASAuthorizationController, didCompleteWithError error: any Error) {
            let nsError = error as NSError
            MainActor.assumeIsolated { finish(.failure(AppleSignIn.signInError(for: nsError))) }
        }

        nonisolated func presentationAnchor(for _: ASAuthorizationController) -> ASPresentationAnchor {
            MainActor.assumeIsolated {
                let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
            }
        }

        private func finish(_ result: Result<AppleCode, any Error>) {
            controller = nil
            let continuation = waiting
            waiting = nil
            continuation?.resume(with: result)
        }

        /// The code and Apple account out of Apple's credential; unreadable without a code.
        nonisolated static func code(from credential: any ASAuthorizationCredential) throws -> AppleCode {
            guard let apple = credential as? ASAuthorizationAppleIDCredential,
                  let data = apple.authorizationCode, let code = String(data: data, encoding: .utf8), !code.isEmpty
            else {
                throw SignInError.unreadableCredential
            }
            return AppleCode(code: code, user: apple.user)
        }
    }
}

extension Session {
    /// Whether the person has removed the app from their Apple ID: asked on
    /// every active scene for Apple sessions (the server learns nothing until
    /// BE0.13). Three seconds, and every failure reads as unknown.
    enum AppleRevocationCheck {
        static let timeout: Duration = .seconds(3)

        static let live: @Sendable (String) async -> AppleCredentialState = { appleUserID in
            await first(timeout: timeout) { answer in
                ASAuthorizationAppleIDProvider().getCredentialState(forUserID: appleUserID) { state, error in
                    guard error == nil else { return answer(.unknown) }
                    switch state {
                    case .authorized, .transferred: answer(.authorized)
                    case .revoked, .notFound: answer(.revoked)
                    @unknown default: answer(.unknown)
                    }
                }
            }
        }

        /// Whichever comes first: `ask`'s answer or the timer (`.unknown`).
        /// One continuation, resumed exactly once; a late answer is dropped.
        static func first(
            timeout: Duration,
            ask: @escaping @Sendable (@escaping @Sendable (AppleCredentialState) -> Void) -> Void
        ) async -> AppleCredentialState {
            await withCheckedContinuation { continuation in
                let resumed = Platform.Box(false)
                let answer: @Sendable (AppleCredentialState) -> Void = { state in
                    let first = resumed.exchange(true) == false
                    if first {
                        continuation.resume(returning: state)
                    }
                }
                Task {
                    try? await Task.sleep(for: timeout)
                    answer(.unknown)
                }
                ask(answer)
            }
        }
    }
}
