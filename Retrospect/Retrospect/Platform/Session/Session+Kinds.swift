//
//  Session+Kinds.swift
//  The session's small kinds (moved out of `Session.swift` to keep it under the file-length limit; unchanged).
//
import Foundation

extension Session {
    /// Why a refresh failed while the credentials were kept. Logged.
    enum RefreshFailure: Sendable, Equatable {
        case offline, timedOut, transport, decoding, rateLimited, server, other

        init(_ kind: Backend.Failure.Kind) {
            switch kind {
            case .offline: self = .offline
            case .timedOut: self = .timedOut
            case .transport: self = .transport
            case .decoding: self = .decoding
            case .rateLimited: self = .rateLimited
            case .internal, .upstreamTimeout, .upstreamUnavailable: self = .server
            default: self = .other
            }
        }
    }

    /// The session's Keychain writes that can fail without ending the session.
    enum KeychainItem: Sendable, Equatable {
        case session, signedInBefore, mirror, sessionClear, pendingInvite
    }

    /// Apple's answer about the person's credential for this app.
    enum AppleCredentialState: Sendable, Equatable {
        case authorized
        /// Revoked or not found: the person removed the app from their Apple ID.
        case revoked
        /// Couldn't be checked now (an error, a timeout): ignored.
        case unknown
    }
}
