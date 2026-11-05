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
