import Foundation

extension Session {
    /// The refresh door's `account_deleted` (contract 00 §3, 1P review M2): the account has a deletion on record. The
    /// only answer the phone takes as proof that its delete landed; `session_revoked` (reuse, an expired family, a
    /// sign-out elsewhere) never is.
    static let accountDeleted = Backend.Failure.Kind.unknown(code: "account_deleted")

    /// What a deletion did, for the screen (C50.1 #4 / C50.2).
    enum DeletionOutcome: Sendable, Equatable {
        /// The server has the account (202, or a dead token after sending): the phone is being erased.
        case deleted
        /// The person closed Apple's sheet: nothing was sent, nothing changes, no message.
        case cancelledAtApple
        /// No connection: nothing was asked, nothing was sent.
        case offline
        /// Nothing was erased; the dialog says why and "delete my account" works again.
        case failed(DeletionProblem)
        /// No token could be made because the server had already ended the session (a refused refresh, and no earlier
        /// try waits): nothing was sent or erased, and the session ended the normal way ("please sign in again").
        case sessionEnded
    }

    /// Why a deletion didn't happen, in the words the dialog needs.
    enum DeletionProblem: Sendable, Equatable {
        /// Apple's sheet signed in with a different Apple account than this one: nothing was sent.
        case differentAppleAccount
        /// Apple couldn't give a code, or the server said the code wasn't this person's (`invalid_credentials`).
        case appleRefused
        /// The request went out but no answer came back: the server may or may not have it.
        case noAnswer
        /// The server answered no (409, 429, 5xx, anything else) or the phone couldn't keep the pending flag.
        case notNow
    }

    /// Why the server said no, logged by kind (never its message).
    enum DeletionFailure: Sendable, Equatable {
        case appleConfirmationRequired, appleRefused, unavailable, rateLimited, other
    }

    /// The deletion's log lines (`Platform.Log.Event.accountDeletion`): steps and kinds, never a code or a token.
    enum DeletionStep: Sendable, Equatable {
        case cancelledAtApple, differentAppleAccount, appleUnavailable, flagNotKept
        case refused(DeletionFailure)
        /// No answer after sending: the flag stays for the next launch.
        case unsure
        case underWay
        /// Everything on the phone is gone.
        case finished
        /// A launch found the flag and a session the server still accepts: the request never landed.
        case resumeCleared
        /// A launch found the flag but couldn't ask the server: kept for the next launch.
        case resumeKept
    }

    /// How the session treats its tokens while a deletion is in flight (`Manager.setDeletionHold`).
    enum DeletionHold: Sendable, Equatable {
        /// Normal.
        case none
        /// The request is out (or a launch is asking whether it landed): a 401 is never answered with a refresh,
        /// and a refresh the server refuses doesn't end the session (no "please sign in again" flash).
        case confirming
        /// The server has it: no token is handed out, so nothing more is sent, and nothing renews or ends.
        case held
    }

    /// Apple's fresh one-time code for this app, and the Apple account it belongs to.
    struct AppleCode: Sendable, Equatable {
        let code: String
        /// `ASAuthorizationAppleIDCredential.user`, compared with the signed-in session's.
        let user: String
    }

    /// Delete my account (PL3.7g.min), the sequence alone: every effect is a port, so tests drive it without Apple,
    /// a server or a phone. The platform builds the ports (`Platform.AppEnvironment.deleteAccount`).
    ///
    /// online? -> Apple's fresh code, when the server needs one (`asksApple`; cancel = nothing) -> the same Apple account?
    /// -> keep the pending flag -> hold the session -> a token -> `DELETE /v2/account` with that token -> 202 = under way
    /// (a plain 401 is checked with one refresh first): hold everything and erase the phone; a 409
    /// `apple_confirmation_required` with no code sent asks Apple after all and sends once more; any other refusal clears
    /// the flag and erases nothing; no answer or a 5xx keeps the flag for the next launch and erases nothing.
    struct AccountDeletion: Sendable {
        struct Ports: Sendable {
            var isOnline: @Sendable () async -> Bool
            /// The signed-in session's Apple account; nil when not known (then the server's own check decides).
            var signedInAppleUser: @Sendable () async -> String?
            /// Whether the server needs Apple's code (`asksApple`: its own `needsAppleConfirmation` once the account has
            /// loaded, else the provider). False: Apple's sheet is not shown first and no code is sent; a 409 asks it then.
            var needsAppleCode: @Sendable () async -> Bool
            /// A token good for the DELETE, got BEFORE it is sent (a refresh happens here, under the hold), and the one the
            /// DELETE carries. Throws when the session can't produce one: then nothing was sent and nothing may be treated
            /// as deleted.
            var prepare: @Sendable () async throws -> String
            /// Apple's sheet. Throws `SignInError.cancelled` when the person closes it.
            var freshAppleCode: @Sendable () async throws -> AppleCode
            /// Whether a flag from an earlier try already waits; nil when it can't be read (read as set: never cleared).
            var isPending: @Sendable () async -> Bool?
            /// Keeps the flag; false when it couldn't be kept (then nothing is sent).
            var markPending: @Sendable () async -> Bool
            var clearPending: @Sendable () async -> Void
            var hold: @Sendable (DeletionHold) async -> Void
            /// `DELETE /v2/account` with the prepared token: no token is fetched on the way, so every failure here is the
            /// server's answer or the network's, never the session's own token fetch.
            var send: @Sendable (_ token: String, _ appleCode: String?) async throws -> Backend.AccountDeletion
            /// The refresh before the request was refused (the server ended the session) and no earlier try waits: the
            /// hold goes and the session ends as any refused refresh ends it.
            var endRevokedSession: @Sendable () async -> Void
            /// After a 401 `unauthenticated`: one refresh tells a locked account from a token that simply expired
            /// (checker m1 on #188: an expired token answers the same 401).
            var probe: @Sendable () async -> DeletionResume
            /// Stops and erases everything per-person on the phone (the store, outbox, media, diagnostics).
            var eraseLocal: @Sendable () async -> Void
            var log: @Sendable (DeletionStep) -> Void
        }

        let ports: Ports

        func run() async -> DeletionOutcome {
            guard await ports.isOnline() else { return .offline }
            var appleCode: String?
            if await ports.needsAppleCode() {
                switch await confirmedWithApple() {
                case let .code(code): appleCode = code
                case let .stop(outcome): return outcome
                }
            }
            return await request(appleCode: appleCode)
        }

        /// What this try knows of an earlier try's flag, read before it sets its own.
        private struct PriorFlag: Equatable {
            /// A flag set (or unreadable): an earlier try may have reached the server, so this try never clears it.
            let mayExist: Bool
            /// A flag known to be set: only this lets a refused refresh read as that try's lock. An unreadable flag is
            /// no evidence of an earlier DELETE (CodeRabbit on #391), so it takes the unsure path and erases nothing.
            let known: Bool

            init(_ read: Bool?) {
                mayExist = read != false
                known = read == true
            }
        }

        /// Flag, hold, token, DELETE, and what the answer means.
        private func request(appleCode: String?) async -> DeletionOutcome {
            let priorFlag = await PriorFlag(ports.isPending())
            guard await ports.markPending() else {
                ports.log(.flagNotKept)
                return .failed(.notNow)
            }
            await ports.hold(.confirming)
            let token: String
            do {
                token = try await ports.prepare()
            } catch {
                return await prepareFailed(error, priorFlag: priorFlag)
            }
            do {
                _ = try await ports.send(token, appleCode)
                return await underWay()
            } catch let failure as Backend.Failure {
                if appleCode == nil, Self.refusal(failure.kind) == .appleConfirmationRequired {
                    return await appleAfterAll(priorFlag: priorFlag)
                }
                return await answered(failure, priorFlag: priorFlag)
            } catch {
                // cancelled while out: whether the server heard is unknown, so the flag stays
                ports.log(.unsure)
                await ports.hold(.none)
                return .failed(.noAnswer)
            }
        }

        /// 409 `apple_confirmation_required` to a DELETE sent with no code (contract 06: the server holds no Apple token,
        /// so nothing was locked): Apple's sheet after all, then the DELETE once more with its code. A 409 to a DELETE
        /// that carried a code is a plain refusal (`answered`), so this runs at most once per try. The 409 comes before the
        /// server's lock, so it says nothing of an earlier try that carried a code: that try's flag stays (CodeRabbit on #391).
        private func appleAfterAll(priorFlag: PriorFlag) async -> DeletionOutcome {
            ports.log(.refused(.appleConfirmationRequired))
            await clearOwnFlag(priorFlag)
            await ports.hold(.none)
            switch await confirmedWithApple() {
            case let .code(code): return await request(appleCode: code)
            case let .stop(outcome): return outcome
            }
        }

        private enum AppleStep {
            case code(String)
            case stop(DeletionOutcome)
        }

        /// Apple's sheet, and the check that it answered for the signed-in Apple account.
        private func confirmedWithApple() async -> AppleStep {
            let apple: AppleCode
            do {
                apple = try await ports.freshAppleCode()
            } catch SignInError.cancelled {
                ports.log(.cancelledAtApple)
                return .stop(.cancelledAtApple)
            } catch {
                ports.log(.appleUnavailable)
                return .stop(.failed(.appleRefused))
            }
            if let expected = await ports.signedInAppleUser(), expected != apple.user {
                ports.log(.differentAppleAccount)
                return .stop(.failed(.differentAppleAccount))
            }
            return .code(apple.code)
        }

        /// No token could be made before the request. `account_deleted` is the server's proof that an earlier try's
        /// delete landed (1P review M2): the phone is erased. `session_revoked` is not: a deleted account always answers
        /// `account_deleted`, so the session ended for another reason (reuse, an expired family, a sign-out) and no
        /// delete landed. Every flag goes, nothing is erased, and the session ends the normal way (back to sign-in,
        /// "please sign in again"). Anything else is no answer: with a flag that may exist it stays for the next launch;
        /// with none the server was never asked, and nothing waits.
        private func prepareFailed(_ error: any Error, priorFlag: PriorFlag) async -> DeletionOutcome {
            let kind = (error as? Backend.Failure)?.kind
            if kind == Session.accountDeleted {
                return await underWay()
            }
            if kind == .sessionRevoked {
                ports.log(.refused(.other))
                await ports.clearPending()
                await ports.endRevokedSession()
                return .sessionEnded
            }
            if priorFlag.mayExist {
                return await unsure()
            }
            ports.log(.refused(.other))
            await ports.clearPending()
            await ports.hold(.none)
            return .failed(.notNow)
        }

        /// What a failure after sending means. The DELETE carries the prepared token, so no token fetch happens on the way
        /// and every failure is the server's or the network's. The server never answers a DELETE with `session_revoked`
        /// (its auth middleware says `unauthenticated`; `session_revoked` comes only from the refresh door); if one ever
        /// came it is never proof: nothing is erased, and an earlier try's flag waits for the launch. Only `account_deleted`
        /// is proof (1P review M2). A plain 401 is checked with one refresh. No answer, or a 5xx (which can come after the server locked the account,
        /// checker m2 on #188), keeps the flag for the next launch's question. A refusal clears only this try's own flag.
        private func answered(_ failure: Backend.Failure, priorFlag: PriorFlag) async -> DeletionOutcome {
            switch failure.kind {
            case Session.accountDeleted:
                return await underWay()
            case .sessionRevoked:
                if priorFlag.mayExist {
                    return await unsure()
                }
                ports.log(.refused(.other))
                await ports.clearPending()
                await ports.hold(.none)
                return .failed(.notNow)
            case .unauthenticated:
                return await afterProbe()
            case .offline, .timedOut, .transport, .decoding, .internal, .upstreamTimeout, .upstreamUnavailable:
                return await unsure()
            default:
                let refusal = Self.refusal(failure.kind)
                ports.log(.refused(refusal))
                await clearOwnFlag(priorFlag)
                await ports.hold(.none)
                return .failed(refusal == .appleRefused ? .appleRefused : .notNow)
            }
        }

        /// The refresh after a 401: `account_deleted` = the account is locked (under way); a new pair = the token had only
        /// expired and the request never reached the lock, and `session_revoked` = the session ended for another reason
        /// (flag cleared, nothing erased either way); no answer = unsure.
        private func afterProbe() async -> DeletionOutcome {
            switch await ports.probe() {
            case .finish:
                return await underWay()
            case .clear:
                ports.log(.resumeCleared)
                await ports.clearPending()
                await ports.hold(.none)
                return .failed(.notNow)
            case .keep:
                return await unsure()
            }
        }

        /// A refusal clears the flag only when this try set it: an earlier try's flag waits for the launch's question.
        private func clearOwnFlag(_ priorFlag: PriorFlag) async {
            if !priorFlag.mayExist {
                await ports.clearPending()
            }
        }

        private func unsure() async -> DeletionOutcome {
            ports.log(.unsure)
            await ports.hold(.none)
            return .failed(.noAnswer)
        }

        private func underWay() async -> DeletionOutcome {
            await ports.hold(.held)
            ports.log(.underWay)
            await ports.eraseLocal()
            return .deleted
        }

        /// Whether a deletion asks Apple first, and so whether the dialog says "you'll confirm with apple first": one
        /// decision for both. The server's word once the account has loaded (contract 06 `deletion.needsAppleConfirmation`:
        /// an Apple identity, revocation on, no Apple token kept); before that, everyone but a Google sign-in. A wrong
        /// guess is never a dead end: a 409 `apple_confirmation_required` asks Apple then (`appleAfterAll`).
        static func asksApple(needsAppleConfirmation: Bool?, signedInWith: Backend.Account.SignedInWith) -> Bool {
            needsAppleConfirmation ?? (signedInWith != .google)
        }

        static func refusal(_ kind: Backend.Failure.Kind) -> DeletionFailure {
            switch kind {
            case .unknown(code: "apple_confirmation_required"): .appleConfirmationRequired
            case .invalidCredentials: .appleRefused
            case .rateLimited: .rateLimited
            case .upstreamUnavailable, .upstreamTimeout, .internal: .unavailable
            default: .other
            }
        }
    }

    /// What a launch with the pending flag set does, decided from the server's answer to `GET /v2/access`.
    enum DeletionResume: Sendable, Equatable {
        /// Nobody is signed in, or the server said `account_deleted`: finish the erase.
        case finish
        /// The server still accepts this session: the request never landed. Clear the flag, erase nothing.
        case clear
        /// The server couldn't be asked: keep the flag for the next launch.
        case keep

        /// The decision for a probe's result (nil = it answered 200).
        static func after(_ failure: Backend.Failure.Kind?) -> DeletionResume {
            switch failure {
            case nil: .clear
            // Only the refresh door's `account_deleted` is proof (1P review M2): a deleted account always answers it.
            case .some(Session.accountDeleted): .finish
            // The session ended for another reason (reuse, an expired family, a sign-out): no delete landed. The flag
            // goes and nothing is erased; the session itself ends on its next refresh, the normal way.
            case .sessionRevoked?: .clear
            // `suspended` alone is a paused person whose request never landed; anything else is no answer: kept.
            default: .keep
            }
        }
    }
}

// MARK: - The session's part

extension Session.Manager {
    /// How the tokens are treated while the account is being deleted (`Session.DeletionHold`).
    func setDeletionHold(_ hold: Session.DeletionHold) {
        deletionHold = hold
    }

    /// The signed-in session's Apple account, to compare with the one Apple's sheet answers for.
    var appleUserID: String? {
        get async { await signedInCredentials?.appleUserID }
    }

    /// Whether anyone is signed in on this phone now.
    var hasCredentials: Bool {
        get async { await signedInCredentials != nil }
    }

    /// Keeps the pending-deletion flag before the request goes out; false when the Keychain refused (then nothing is sent).
    func markDeletionPending() async -> Bool {
        do {
            try await store.markDeletionPending()
            return true
        } catch {
            return false
        }
    }

    /// The server never heard it: the flag goes and nothing is erased.
    func clearDeletionPending() async {
        try? await store.clearDeletionPending()
    }

    /// A deletion's refresh was refused before anything was sent, with no earlier try waiting: the hold goes, and the
    /// refresh is asked once more outside it, so the server's refusal ends the session the normal way ("please sign in
    /// again"; the store stays on the phone, as for any server-ended session). With no answer it ends on the next refresh.
    func endAfterRefusedRefresh() async {
        deletionHold = .none
        guard await signedInCredentials != nil else { return }
        _ = try? await refresh()
    }

    /// One refresh, under the deletion's hold (a refused refresh doesn't end the session here): `account_deleted` means the
    /// account is locked; a new pair means it isn't (the 401 was only an expired token), and so does `session_revoked`.
    func probeDeletion() async -> Session.DeletionResume {
        do {
            _ = try await refresh()
            return .clear
        } catch let failure as Backend.Failure {
            return .after(failure.kind)
        } catch {
            return .keep
        }
    }

    /// Whether a sent deletion waits to be finished on this phone; nil when the Keychain can't be read yet.
    var isDeletionPending: Bool? {
        get async { try? await store.isDeletionPending() }
    }
}

// MARK: - On the platform

extension Platform.AppEnvironment {
    /// "delete my account": Apple's fresh code, `DELETE /v2/account`, and on the 202 the person's store, outbox, media
    /// and diagnostics are erased at once while the session is held (nothing more is sent, nothing signs out under the
    /// goodbye). The session itself ends in `finishAccountDeletion`, after the goodbye.
    func deleteAccount(apple: any Session.AppleReauthorizing) async -> Session.DeletionOutcome {
        let session = session
        let client = client
        let reachability = reachability
        let log = log
        // The server's own word on whether Apple must confirm (contract 06 `deletion.needsAppleConfirmation`, the fact the
        // dialog's line reads too); before the account has loaded, the provider answers (`Session.AccountDeletion.asksApple`).
        let account = person?.accountData.state.account
        let needsAppleConfirmation = account?.needsAppleConfirmation
        let accountProvider = account?.signedInWith
        let usesApple: @Sendable () async -> Bool = {
            Self.usesApple(
                needsAppleConfirmation: needsAppleConfirmation, accountProvider: accountProvider,
                credentials: await session.signedInCredentials
            )
        }
        let deletion = Session.AccountDeletion(ports: .init(
            isOnline: { await reachability.isOnline },
            signedInAppleUser: { await session.appleUserID },
            needsAppleCode: { await usesApple() },
            prepare: { try await session.accessToken() },
            freshAppleCode: { try await apple.freshCode() },
            isPending: { await session.isDeletionPending },
            markPending: { await session.markDeletionPending() },
            clearPending: { await session.clearDeletionPending() },
            hold: { await session.setDeletionHold($0) },
            send: { try await client.send(Backend.Endpoints.DeleteAccount(appleAuthorizationCode: $1), token: $0) },
            endRevokedSession: { await session.endAfterRefusedRefresh() },
            probe: { await session.probeDeletion() },
            eraseLocal: { [weak self] in await self?.eraseForDeletion() },
            log: { log.record(.accountDeletion($0)) }
        ))
        return await deletion.run()
    }

    /// Whether the deletion asks Apple, decided as the dialog decides its line (`Session.AccountDeletion.asksApple`): the
    /// server's word once the account has loaded, else the account's provider, else the session's.
    nonisolated static func usesApple(
        needsAppleConfirmation: Bool?, accountProvider: Backend.Account.SignedInWith?, credentials: Session.Credentials?
    ) -> Bool {
        let provider = accountProvider ?? credentials.flatMap { Backend.Account.SignedInWith(rawValue: $0.provider.rawValue) } ?? .unknown
        return Session.AccountDeletion.asksApple(needsAppleConfirmation: needsAppleConfirmation, signedInWith: provider)
    }

    /// After the goodbye (or at a launch that found the deletion under way): everything on the phone goes, the
    /// session included, deeper than Log Out (`hasSignedInBefore`, the pending invite and Apple's kept first
    /// authorization too), and the root shows the first-time splash.
    func finishAccountDeletion() async {
        await eraseForDeletion()
        if await session.endAfterDeletion() {
            log.record(.accountDeletion(.finished))
        }
        await pendingInvite.refresh()
    }

    /// At launch: a pending flag means a deletion was sent and the phone wasn't erased. Nobody signed in, or the
    /// server refusing the session, finishes it; a session the server still accepts means the request never landed
    /// (the flag goes, nothing is erased); no answer keeps the flag for the next launch.
    func resumeAccountDeletionIfPending() async {
        guard await session.isDeletionPending == true else { return }
        guard await session.hasCredentials else {
            await finishAccountDeletion()
            return
        }
        await session.setDeletionHold(.confirming)
        let decision: Session.DeletionResume
        do {
            _ = try await client.send(Backend.Endpoints.Access())
            decision = .after(nil)
        } catch let failure as Backend.Failure where failure.kind == .unauthenticated {
            decision = await session.probeDeletion() // an expired token answers 401 too (checker m1 on #188)
        } catch let failure as Backend.Failure {
            decision = .after(failure.kind)
        } catch {
            decision = .keep
        }
        switch decision {
        case .finish:
            await session.setDeletionHold(.held)
            await finishAccountDeletion()
        case .clear:
            await session.clearDeletionPending()
            await session.setDeletionHold(.none)
            log.record(.accountDeletion(.resumeCleared))
        case .keep:
            await session.setDeletionHold(.none)
            log.record(.accountDeletion(.resumeKept))
        }
    }
}
