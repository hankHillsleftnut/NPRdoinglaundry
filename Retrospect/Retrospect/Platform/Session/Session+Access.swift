//
//  Session+Access.swift
//  FR.b1.data: an access state written for one person only. The first run's `complete` receipt lands for the
//  person who answered; one that arrives after someone else signed in changes nothing. (In its own file: the
//  manager is at the file-length cap.)
//
import Foundation

extension Session.Manager {
    /// The core method checks this account after startup and before mutation, including its storage hop.
    func setAccess(_ access: Session.AccessState, for userID: String) async {
        await setAccess(access, expectedUserID: userID)
    }

    #if DEBUG
    /// One-shot held-mutation seam for real-manager account-switch regressions; absent from Release.
    func holdAccessMutation(_ before: @escaping @Sendable () async -> Void) {
        beforeAccessMutation = before
    }
    #endif
}
