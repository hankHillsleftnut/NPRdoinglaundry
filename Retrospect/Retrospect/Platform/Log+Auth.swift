//
//  Log+Auth.swift
//  The fixed log lines of the Apple and Google sign-in doors: no token, nonce or email, only the route.
//
import os

extension Platform.Log.SystemSink {
    func record(sentAuth path: Backend.PathTemplate, status: Int, ms: Int) {
        switch path {
        case .authApple: logger.info("request /v2/auth/apple: status \(status), \(ms) ms")
        case .authGoogle: logger.info("request /v2/auth/google: status \(status), \(ms) ms")
        default: break
        }
    }

    func record(unknownAuth path: Backend.PathTemplate) {
        switch path {
        case .authApple: logger.error("unknown error code from /v2/auth/apple")
        case .authGoogle: logger.error("unknown error code from /v2/auth/google")
        default: break
        }
    }

    func record(replayedAuth path: Backend.PathTemplate) {
        switch path {
        case .authApple: logger.info("401 on /v2/auth/apple: refreshed and replayed once")
        case .authGoogle: logger.info("401 on /v2/auth/google: refreshed and replayed once")
        default: break
        }
    }
}

extension Platform.Log.SystemSink {
    /// The sign-in doors' own lines (B.signin-retry): the wake, the one retry, and every ending that shows nothing.
    /// Fixed words and integers only.
    func recordSignIn(_ event: Platform.Log.Event) {
        switch event {
        case let .serverWoken(status, ms):
            logger.info("sign-in: server wake answered status \(status) in \(ms) ms")
        case let .signInRetried(provider, code):
            record(retried: provider, code: code)
        case let .appleSheetEnded(code, dismissed):
            if dismissed {
                logger.info("sign-in: apple sheet dismissed, code \(code)")
            } else {
                logger.error("sign-in: apple sheet failed, code \(code)")
            }
        case let .signInEndedQuietly(provider, reason):
            record(endedQuietly: provider, reason: reason)
        default:
            break
        }
    }

    /// Two fixed lines: which door was sent again, and why (a closed list of reasons, each its own words).
    private func record(retried provider: Session.Provider, code: Store.FailureCode) {
        switch code {
        case .timedOut: logger.info("sign-in: no answer in time")
        case .offline: logger.info("sign-in: the connection dropped mid-call")
        case .transport: logger.info("sign-in: the server could not be reached")
        case .upstreamTimeout: logger.info("sign-in: the server said it took too long")
        case .upstreamUnavailable: logger.info("sign-in: the server said it was not ready")
        default: logger.info("sign-in: no real answer")
        }
        switch provider {
        case .apple: logger.info("sign-in: /v2/auth/apple sent once more")
        case .google: logger.info("sign-in: /v2/auth/google sent once more")
        case .unknown: break
        }
    }

    private func record(endedQuietly provider: Session.Provider, reason: Session.QuietEnd) {
        switch (provider, reason) {
        case (.apple, .sheetDismissed): logger.info("sign-in ended quietly: apple, sheet dismissed")
        case (.apple, .taskCancelled): logger.info("sign-in ended quietly: apple, task cancelled")
        case (.apple, .alreadyRunning): logger.info("sign-in ended quietly: apple, a sign-in was already running")
        case (.google, .sheetDismissed): logger.info("sign-in ended quietly: google, sheet dismissed")
        case (.google, .taskCancelled): logger.info("sign-in ended quietly: google, task cancelled")
        case (.google, .alreadyRunning): logger.info("sign-in ended quietly: google, a sign-in was already running")
        case (.unknown, _): break
        }
    }
}
