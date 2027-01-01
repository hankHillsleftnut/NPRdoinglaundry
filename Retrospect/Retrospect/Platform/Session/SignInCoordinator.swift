import AuthenticationServices
import Foundation
import Observation

extension Session {
    /// What the coordinator needs from Sign in with Apple's two callbacks (`AppleSignIn` is the real one).
    @MainActor
    protocol AppleSigningIn: AnyObject {
        /// The sign-in page is up: start waking the server (B.signin-retry). Sends nothing about the person.
        func warm()
        func prepare(_ request: ASAuthorizationAppleIDRequest)
        func complete(_ result: Result<ASAuthorization, any Error>) async throws -> SignInOutcome
    }

    /// Apple and configured Google sign-in on the new backend, handing `Session.Manager`
    /// its credential through the same installer.
    ///
    /// A screen puts `SignInWithAppleButton(onRequest: coordinator.prepare, onCompletion: { coordinator.finish($0) })`
    /// on itself and reads `phase`. The coordinator never shows anything: a cancelled sheet is quiet
    /// (`.idle`, and logged with its reason), every other failure is `.failed` with words the screen may show as they are. On success
    /// the session publishes `.signedIn`, which is what moves the app on; `outcome` says who signed in
    /// and where they stand (waitlisted, approved) for a screen that wants to react at once.
    @MainActor @Observable
    final class SignInCoordinator {
        enum Phase: Equatable {
            case idle
            /// Apple answered; the server and the Keychain are being asked.
            case signingIn
            case failed(Flows.Failure)
        }

        /// How one sign-in ended. Never carries a token, a nonce or Apple's credential.
        enum Completion: Equatable {
            case signedIn(SignInOutcome)
            /// The person dismissed Apple's sheet: nothing changed, nothing to show.
            case cancelled
            case failed(Flows.Failure)
            /// A sign-in was already running; this call did nothing. Show nothing: the first attempt may still succeed.
            case alreadyRunning
        }

        private(set) var phase: Phase = .idle
        /// The last sign-in's outcome; cleared the moment a new attempt starts.
        private(set) var outcome: SignInOutcome?

        @ObservationIgnored private let apple: any AppleSigningIn
        @ObservationIgnored private let log: any Platform.LogSink
        @ObservationIgnored private let google: GoogleSignIn?
        /// Where "sign in with apple / google" is recorded, by id only; nil records nothing.
        @ObservationIgnored private let taps: Platform.Diagnostics.Recorder?

        init(apple: any AppleSigningIn, log: any Platform.LogSink, google: GoogleSignIn? = nil, taps: Platform.Diagnostics.Recorder? = nil) {
            self.taps = taps
            self.apple = apple
            self.log = log
            self.google = google
        }

        var offersGoogle: Bool {
            google != nil
        }

        func completeGoogle() async -> Completion {
            guard let google else { return .cancelled }
            guard phase != .signingIn else { return alreadyRunning(.google) }
            phase = .signingIn
            outcome = nil
            await taps?.tapped(.signInGoogle, fallback: .signIn)
            do {
                let signedIn = try await google.run()
                outcome = signedIn
                phase = .idle
                log.record(.signedIn(provider: .google, isNew: signedIn.isNew))
                return .signedIn(signedIn)
            } catch {
                return ended(with: error, provider: .google)
            }
        }

        /// The sign-in page appeared: the server is woken now, so it has the longest head start before the
        /// person's tap (B.signin-retry). Opening the sheet wakes it again if that call has already answered.
        func warm() {
            apple.warm()
        }

        /// The button's `onRequest`: asks for the name and email and binds a new nonce.
        func prepare(_ request: ASAuthorizationAppleIDRequest) {
            guard phase != .signingIn else { return }
            // a new tap starts clean: the last failure's words go as the sheet opens
            if case .failed = phase {
                phase = .idle
            }
            apple.prepare(request)
            Task { [taps] in await taps?.tapped(.signInApple, fallback: .signIn) }
        }

        /// The button's `onCompletion`. Starts the sign-in; read `phase` for the result.
        func finish(_ result: Result<ASAuthorization, any Error>) {
            Task { _ = await complete(result) }
        }

        /// The sign-in itself, awaitable (a screen with its own phase, and tests). A second call while one is
        /// running does nothing and returns `.alreadyRunning` (a screen shows nothing for it). Always ends in a terminal phase,
        /// even when the calling task is cancelled.
        @discardableResult
        func complete(_ result: Result<ASAuthorization, any Error>) async -> Completion {
            guard phase != .signingIn else { return alreadyRunning(.apple) }
            phase = .signingIn
            outcome = nil
            do {
                let signedIn = try await apple.complete(result)
                outcome = signedIn
                phase = .idle
                return .signedIn(signedIn)
            } catch {
                return ended(with: error, provider: .apple)
            }
        }

        /// A failed attempt's terminal phase and what the caller is told. An ending that shows nothing is
        /// logged with its reason (B.signin-retry): the log is then the only trace of it.
        private func ended(with error: any Error, provider: Provider) -> Completion {
            phase = Self.phase(after: error, callerCancelled: Task.isCancelled)
            if case let .failed(failure) = phase {
                return .failed(failure)
            }
            log.record(.signInEndedQuietly(provider: provider, reason: error is CancellationError ? .taskCancelled : .sheetDismissed))
            return .cancelled
        }

        private func alreadyRunning(_ provider: Provider) -> Completion {
            log.record(.signInEndedQuietly(provider: provider, reason: .alreadyRunning))
            return .alreadyRunning
        }

        /// The person saw the failure and moved on.
        func dismissFailure() {
            if case .failed = phase {
                phase = .idle
            }
        }

        /// What a failure means for the screen: a dismissed sheet is nothing; the server's own words pass
        /// through; a refused save is "unlock and try again"; everything else is a plain "try again".
        ///
        /// A cancellation is quiet only when the caller itself was cancelled (its screen went away). A request
        /// that was cancelled under a caller who is still waiting is a real failure, and says so
        /// (B.signin-retry: it used to end with nothing on screen, which read as "the tap did nothing").
        nonisolated static func phase(after error: any Error, callerCancelled: Bool) -> Phase {
            switch error {
            case is CancellationError:
                return callerCancelled ? .idle : .failed(Flows.Failure(.unknown))
            case let signIn as SignInError:
                if signIn == .cancelled {
                    return .idle
                }
                return .failed(Flows.Failure(.unknown))
            case let failure as Backend.Failure:
                return .failed(failure.flowFailure)
            case is KeychainError:
                return .failed(Flows.Failure(.unknown, message: "couldn't save your sign-in on this phone. unlock it and try again."))
            default:
                return .failed(Flows.Failure(.unknown))
            }
        }
    }
}

extension Session.AppleSignIn: Session.AppleSigningIn {}
