import Foundation
import os

extension Platform {
    /// The one way new code logs. An event is a closed list of cases carrying
    /// only enums and counts, so a log line can never hold someone's words, a
    /// token or a URL. Each byte that needs a new line adds a case here.
    enum Log {}

    /// Where log events go. Production uses `Log.SystemSink`; tests and previews
    /// use `Log.Recorder`.
    protocol LogSink: Sendable {
        func record(_ event: Log.Event)
    }
}

extension Platform.Log {
    enum Listening: Equatable, Sendable {
        case started, ended, unavailable
    }

    enum Outbox: Equatable, Sendable {
        case enqueued(operation: Store.OutboxOperation)
        /// One drain finished: how many items landed, how many were refused for good.
        case drained(sent: Int, failed: Int)
        case sent(operation: Store.OutboxOperation, attempts: Int, ms: Int)
        /// A retryable failure: the item waits for its next attempt.
        case retry(operation: Store.OutboxOperation, code: Store.FailureCode)
        /// Refused for good (or out of attempts): the item is dead, its entity failed.
        case dead(operation: Store.OutboxOperation, code: Store.FailureCode)
        /// The pass stopped early: offline, or the session needs attention.
        case paused(code: Store.FailureCode)
    }

    enum Event: Equatable, Sendable {
        case listening(Listening)
        /// The session was refreshed.
        case refreshed
        /// The outbox (PL2.2): what was queued, sent, retried, refused or paused. No text, no ids.
        case outbox(Outbox)
        /// One request finished: its door, the HTTP status (0 when nothing came
        /// back) and how long it took.
        case requestSent(path: Backend.PathTemplate, status: Int, ms: Int)
        /// A door answered with an error code outside the contract's list. The
        /// code itself is never logged.
        case unknownErrorCode(path: Backend.PathTemplate)
        /// Someone signed in (PL1.4): which provider, and whether the account is new.
        case signedIn(provider: Session.Provider, isNew: Bool)
        /// The wake call sent as a sign-in sheet opens answered (B.signin-retry): its status (0 when nothing came back) and time.
        case serverWoken(status: Int, ms: Int)
        /// A sign-in call got no real answer and was sent once more (B.signin-retry): which door, and why.
        case signInRetried(provider: Session.Provider, code: Store.FailureCode)
        /// Apple's sheet ended without a credential (B.signin-retry): Apple's error code, and whether it means "dismissed".
        case appleSheetEnded(code: Int, dismissed: Bool)
        /// A sign-in ended with nothing shown (B.signin-retry): which door, and why.
        case signInEndedQuietly(provider: Session.Provider, reason: Session.QuietEnd)
        /// The system couldn't make random bytes for a sign-in nonce (PL1.4), so
        /// the sign-in was not sent; `status` is what `SecRandomCopyBytes` returned.
        case nonceUnavailable(status: OSStatus)
        /// The launch install check ran (PL1.3): what it found.
        case installChecked(Session.InstallCheck)
        /// The launch install check failed with this Keychain status; the next
        /// launch tries again.
        case installCheckFailed(status: OSStatus)
        /// The launch install check threw something that isn't a Keychain error.
        case installCheckErrored
        /// A refresh was sent again after a dropped answer (PL1.5).
        case refreshRetried
        /// A refresh failed and the credentials were kept (PL1.5).
        case refreshFailed(Session.RefreshFailure)
        /// The server ended the session (`session_revoked`, or a refresh token
        /// it called malformed); the device signed out (PL1.5).
        case sessionRevoked
        /// This device signed out, and whether the server was told.
        case signedOut(reason: Session.SignedOutReason, serverNotified: Bool)
        /// A 401 on an authenticated door was answered with one refresh and one replay.
        case requestReplayed(path: Backend.PathTemplate)
        /// A Keychain write of one of the session's items failed; the session
        /// carries on in memory and the write is tried again later.
        case keychainWriteFailed(Session.KeychainItem, status: OSStatus)
        /// The session couldn't be read: the phone is locked (`errSecInteractionNotAllowed`)
        /// or the Keychain answered another status. Read again on the next active scene.
        case sessionLocked(status: OSStatus)
        /// The session manager was asked for the server before the client was connected.
        case sessionNotConnected
        /// Apple says the person removed the app from their Apple ID: signed out.
        case appleCredentialRevoked
        /// The old client's 401 went through the bridge: what came back.
        case legacyRefresh(Platform.Bridges.LegacyRefresh)
        /// `-Environment staging` resolved to the backend on this Mac (no Render staging yet).
        case stagingResolvedToLocal
        /// An invite code arrived (a link or a typed code) and was kept. Never the code.
        case inviteReceived
        /// A pending code was checked (PL1.7d): what came back.
        case inviteChecked(Session.InviteCheckOutcome)
        /// A tear redeemed, or didn't.
        case inviteTorn(Session.InviteTearOutcome)
        /// The version floor was checked (PL1.6): what it found.
        case versionFloor(Platform.VersionFloorOutcome)
        /// A version string couldn't be read; logged once per process and side.
        case versionUnreadable(Platform.UnreadableVersion)
        /// A launch argument was ignored (debug builds only).
        case launchOptionIgnored(Platform.LaunchOptions.Problem)
        /// A batch of diagnostics couldn't be written; it was dropped.
        case diagnosticsWriteFailed
        /// A link was not a destination (PL5.2): what kind of address it was, never the address.
        case routeUnknown(Routing.UnknownKind)
        /// Audio could not be played (PLP.1a): which step failed, never what was playing.
        case playbackTrouble(Platform.Media.Trouble)
        /// A step of deleting the account (PL3.7g.min): what happened, never the Apple code, a token or an id.
        case accountDeletion(Session.DeletionStep)
    }

    /// Writes to the unified log, subsystem `com.shauryanarang.Retrospect`,
    /// category `platform`. Every line is a fixed string; only integers are
    /// interpolated, and the system keeps those public by default, so nothing
    /// is marked `.public`.
    struct SystemSink: Platform.LogSink {
        let logger = Logger(subsystem: "com.shauryanarang.Retrospect", category: "platform")

        func record(_ event: Event) {
            switch event {
            case let .listening(state):
                record(state)
            case .refreshed:
                logger.info("session refreshed")
            case let .outbox(event):
                record(event)
            case let .requestSent(path, status, ms):
                record(sent: path, status: status, ms: ms)
            case let .unknownErrorCode(path):
                record(unknownCodeFrom: path)
            case let .launchOptionIgnored(problem):
                record(problem)
            case .refreshRetried, .refreshFailed, .sessionRevoked, .signedOut, .requestReplayed, .keychainWriteFailed, .signedIn,
                 .nonceUnavailable:
                recordSession(event)
            case .serverWoken, .signInRetried, .appleSheetEnded, .signInEndedQuietly:
                recordSignIn(event)
            case .installChecked, .installCheckFailed, .installCheckErrored, .sessionLocked, .sessionNotConnected, .appleCredentialRevoked,
                 .legacyRefresh, .stagingResolvedToLocal, .diagnosticsWriteFailed:
                recordDevice(event)
            case .inviteReceived, .inviteChecked, .inviteTorn, .versionFloor, .versionUnreadable, .routeUnknown, .playbackTrouble,
                 .accountDeletion:
                recordGate(event)
            }
        }

        private func record(_ state: Listening) {
            switch state {
            case .started: logger.info("listening started")
            case .ended: logger.info("listening ended")
            case .unavailable: logger.info("listening unavailable")
            }
        }

        /// The invite's and the version floor's lines (PL1.6, PL1.7).
        private func recordGate(_ event: Event) {
            switch event {
            case .inviteReceived:
                logger.info("invite code received")
            case let .inviteChecked(outcome):
                record(checked: outcome)
            case let .inviteTorn(outcome):
                record(torn: outcome)
            case let .versionFloor(outcome):
                record(floor: outcome)
            case let .versionUnreadable(which):
                record(unreadable: which)
            case let .routeUnknown(kind):
                record(unknownLink: kind)
            case let .playbackTrouble(trouble):
                record(trouble: trouble)
            case let .accountDeletion(step):
                record(deletion: step)
            default:
                break
            }
        }

        private func record(unknownLink kind: Routing.UnknownKind) {
            switch kind {
            case .appLink: logger.info("link ignored: an app link that is not a route")
            case .inviteHostLink: logger.info("link ignored: an address on the invite host that is not an invite")
            case .other: logger.info("link ignored: not a destination")
            }
        }

        private func record(trouble: Platform.Media.Trouble) {
            switch trouble {
            case .sessionPrepare: logger.error("player: the audio session could not be prepared")
            case .sessionActivate: logger.error("player: the audio session could not be activated")
            case .itemFailed: logger.error("player: the audio could not be played")
            case .couldNotLoad: logger.error("player: the audio could not be loaded")
            // P.load-audio: why there was no audio; fixed words per cause, so they are safe to show in the log
            default: logger.error("player: no audio, \(trouble.noAudioWords, privacy: .public)")
            }
        }

        private func record(floor outcome: Platform.VersionFloorOutcome) {
            switch outcome {
            case .current: logger.info("version floor: this build is current")
            case .updateRequired: logger.error("version floor: this build must update")
            case .askFailed: logger.info("version floor: meta couldn't be asked, next scene")
            }
        }

        private func record(unreadable which: Platform.UnreadableVersion) {
            switch which {
            case .running: logger.error("version floor: the running version is unreadable")
            case .floor: logger.error("version floor: the server's minimum version is unreadable")
            }
        }

        /// The session's lines (PL1.5), kept apart so each switch stays small.
        private func recordSession(_ event: Event) {
            switch event {
            case .refreshRetried:
                logger.info("session refresh sent again after a dropped answer")
            case let .refreshFailed(failure):
                record(failure)
            case .sessionRevoked:
                logger.error("session revoked by the server: signed out")
            case let .signedOut(reason, serverNotified):
                record(signedOut: reason, serverNotified: serverNotified)
            case let .requestReplayed(path):
                record(replayed: path)
            case let .keychainWriteFailed(item, status):
                record(writeFailed: item, status: status)
            case let .signedIn(provider, isNew):
                record(signedInWith: provider, isNew: isNew)
            case let .nonceUnavailable(status):
                logger.error("sign-in nonce unavailable: random status \(status)")
            default:
                break
            }
        }

        /// The phone's and the old app's lines (PL1.3, PL1.5).
        private func recordDevice(_ event: Event) {
            switch event {
            case let .installChecked(check):
                record(check)
            case let .installCheckFailed(status):
                logger.error("install check failed: keychain status \(status)")
            case .installCheckErrored:
                logger.error("install check failed with an error that isn't a keychain status")
            case let .sessionLocked(status):
                logger.info("session unreadable, read again when active: keychain status \(status)")
            case .sessionNotConnected:
                logger.error("session manager asked for the server before the client was connected")
            case .appleCredentialRevoked:
                logger.info("apple credential revoked or not found: signed out")
            case let .legacyRefresh(outcome):
                record(legacy: outcome)
            case .stagingResolvedToLocal:
                logger.info("environment staging resolved to the backend on this Mac")
            case .diagnosticsWriteFailed:
                logger.error("diagnostics: a batch couldn't be written, dropped")
            default:
                break
            }
        }

        /// One fixed line per door: the template is never interpolated.
        private func record(sent path: Backend.PathTemplate, status: Int, ms: Int) {
            switch path {
            case .youPortrait, .youUnderstanding, .youNodeByKindByID, .youClaimVerdict, .youSearch, .youSearchSources, .youSourceByKindByID, .sources:
                record(sentYou: path, status: status, ms: ms)
            case .meta: logger.info("request /v2/meta: status \(status), \(ms) ms")
            case .diagnostics, .events, .feedback: record(sentDiagnostics: path, status: status, ms: ms)
            case .entries: logger.info("request /v2/entries: status \(status), \(ms) ms")
            case .entriesToday, .briefsLatest, .briefsEnabled, .briefByID, .conversation, .guesses, .entryByID,
                 .journalMessages, .threads, .threadByID, .threadReply:
                record(sentJournal: path, status: status, ms: ms)
            case .authApple, .authGoogle: record(sentAuth: path, status: status, ms: ms)
            case .authRefresh: logger.info("request /v2/auth/refresh: status \(status), \(ms) ms")
            case .authSignout: logger.info("request /v2/auth/signout: status \(status), \(ms) ms")
            case .guessByID: logger.info("request /v2/guesses/:id: status \(status), \(ms) ms")
            case .access, .waitlist, .invitesCheck, .invitesRedeem, .invitesMine, .invitePreview, .account, .podcasts, .episodeByID,
                 .episodeFeedback, .onboardingAnswers, .onboardingComplete, .onboardingReflect, .voiceSpeak, .onboardingDreaming,
                 .sourceConnect, .knowsYou, .sourceConnected, .sourceBatches, .goalsRead:
                record(sentInvite: path, status: status, ms: ms)
            }
        }

        private func record(sentJournal path: Backend.PathTemplate, status: Int, ms: Int) {
            switch path {
            case .entriesToday: logger.info("request /v2/entries/today: status \(status), \(ms) ms")
            case .briefsLatest: logger.info("request /v2/briefs/latest: status \(status), \(ms) ms")
            case .briefsEnabled: logger.info("request /v2/briefs/enabled: status \(status), \(ms) ms")
            case .briefByID: logger.info("request /v2/briefs/:id: status \(status), \(ms) ms")
            case .conversation: logger.info("request /v2/conversation: status \(status), \(ms) ms")
            case .guesses: logger.info("request /v2/guesses: status \(status), \(ms) ms")
            case .entryByID: logger.info("request /v2/entries/:id: status \(status), \(ms) ms")
            case .journalMessages, .threads, .threadByID, .threadReply: record(sentThreads: path, status: status, ms: ms)
            default: break
            }
        }

        private func record(unknownCodeFromJournal path: Backend.PathTemplate) {
            switch path {
            case .entriesToday: logger.error("unknown error code from /v2/entries/today")
            case .briefsLatest: logger.error("unknown error code from /v2/briefs/latest")
            case .briefsEnabled: logger.error("unknown error code from /v2/briefs/enabled")
            case .briefByID: logger.error("unknown error code from /v2/briefs/:id")
            case .conversation: logger.error("unknown error code from /v2/conversation")
            case .guesses: logger.error("unknown error code from /v2/guesses")
            case .entryByID: logger.error("unknown error code from /v2/entries/:id")
            case .journalMessages, .threads, .threadByID, .threadReply: record(unknownCodeFromThreads: path)
            default: break
            }
        }

        private func record(replayedJournal path: Backend.PathTemplate) {
            switch path {
            case .entriesToday: logger.info("401 on /v2/entries/today: refreshed and replayed once")
            case .briefsLatest: logger.info("401 on /v2/briefs/latest: refreshed and replayed once")
            case .briefsEnabled: logger.info("401 on /v2/briefs/enabled: refreshed and replayed once")
            case .briefByID: logger.info("401 on /v2/briefs/:id: refreshed and replayed once")
            case .conversation: logger.info("401 on /v2/conversation: refreshed and replayed once")
            case .guesses: logger.info("401 on /v2/guesses: refreshed and replayed once")
            case .entryByID: logger.info("401 on /v2/entries/:id: refreshed and replayed once")
            case .journalMessages, .threads, .threadByID, .threadReply: record(replayedThreads: path)
            default: break
            }
        }

        private func record(sentInvite path: Backend.PathTemplate, status: Int, ms: Int) {
            switch path {
            case .access: logger.info("request /v2/access: status \(status), \(ms) ms")
            case .waitlist: logger.info("request /v2/waitlist: status \(status), \(ms) ms")
            case .invitesCheck: logger.info("request /v2/invites/check: status \(status), \(ms) ms")
            case .invitesRedeem: logger.info("request /v2/invites/redeem: status \(status), \(ms) ms")
            case .invitesMine: logger.info("request /v2/invites/mine: status \(status), \(ms) ms")
            case .invitePreview: logger.info("request /public/invites/:code: status \(status), \(ms) ms")
            case .account: logger.info("request /v2/account: status \(status), \(ms) ms")
            case .podcasts, .episodeByID, .episodeFeedback, .onboardingAnswers, .onboardingComplete, .onboardingReflect, .voiceSpeak, .onboardingDreaming,
                 .goalsRead: record(
                    sentFirstRun: path,
                    status: status,
                    ms: ms
                )
            case .sourceConnect, .knowsYou, .sourceConnected, .sourceBatches: record(sentSources: path, status: status, ms: ms)
            default: break
            }
        }

        private func record(unknownCodeFrom path: Backend.PathTemplate) {
            switch path {
            case .youPortrait, .youUnderstanding, .youNodeByKindByID, .youClaimVerdict, .youSearch, .youSearchSources, .youSourceByKindByID, .sources:
                record(unknownCodeFromYou: path)
            case .meta: logger.error("unknown error code from /v2/meta")
            case .diagnostics, .events, .feedback: record(unknownCodeFromDiagnostics: path)
            case .entries: logger.error("unknown error code from /v2/entries")
            case .entriesToday, .briefsLatest, .briefsEnabled, .briefByID, .conversation, .guesses, .entryByID,
                 .journalMessages, .threads, .threadByID, .threadReply: record(unknownCodeFromJournal: path)
            case .authApple, .authGoogle: record(unknownAuth: path)
            case .authRefresh: logger.error("unknown error code from /v2/auth/refresh")
            case .authSignout: logger.error("unknown error code from /v2/auth/signout")
            case .guessByID: logger.error("unknown error code from /v2/guesses/:id")
            case .access, .waitlist, .invitesCheck, .invitesRedeem, .invitesMine, .invitePreview, .account, .podcasts, .episodeByID,
                 .episodeFeedback, .onboardingAnswers, .onboardingComplete, .onboardingReflect, .voiceSpeak, .onboardingDreaming,
                 .sourceConnect, .knowsYou, .sourceConnected, .sourceBatches, .goalsRead:
                record(unknownCodeFromInvite: path)
            }
        }

        private func record(unknownCodeFromInvite path: Backend.PathTemplate) {
            switch path {
            case .access: logger.error("unknown error code from /v2/access")
            case .waitlist: logger.error("unknown error code from /v2/waitlist")
            case .invitesCheck: logger.error("unknown error code from /v2/invites/check")
            case .invitesRedeem: logger.error("unknown error code from /v2/invites/redeem")
            case .invitesMine: logger.error("unknown error code from /v2/invites/mine")
            case .invitePreview: logger.error("unknown error code from /public/invites/:code")
            case .account: logger.error("unknown error code from /v2/account")
            case .podcasts, .episodeByID, .episodeFeedback, .onboardingAnswers, .onboardingComplete, .onboardingReflect, .voiceSpeak, .onboardingDreaming,
                 .goalsRead: record(unknownCodeFromFirstRun: path)
            case .sourceConnect, .knowsYou, .sourceConnected, .sourceBatches: record(unknownCodeFromSources: path)
            default: break
            }
        }

        private func record(signedInWith provider: Session.Provider, isNew: Bool) {
            switch provider {
            case .apple: logger.info("signed in with apple, new account: \(isNew)")
            case .google: logger.info("signed in with google, new account: \(isNew)")
            case .unknown: logger.info("signed in with an unknown provider, new account: \(isNew)")
            }
        }

        private func record(_ failure: Session.RefreshFailure) {
            switch failure {
            case .offline: logger.info("session refresh failed: offline, credentials kept")
            case .timedOut: logger.info("session refresh failed: timed out, credentials kept")
            case .transport: logger.info("session refresh failed: transport, credentials kept")
            case .decoding: logger.error("session refresh failed: unreadable answer, credentials kept")
            case .rateLimited: logger.info("session refresh failed: rate limited, credentials kept")
            case .server: logger.error("session refresh failed: server error, credentials kept")
            case .other: logger.error("session refresh failed: unexpected answer, credentials kept")
            }
        }

        private func record(signedOut reason: Session.SignedOutReason, serverNotified: Bool) {
            switch reason {
            case .none: logger.info("signed out, server notified: \(serverNotified)")
            case .revoked: logger.info("signed out after revocation, server notified: \(serverNotified)")
            case .signedOut: logger.info("signed out by the person, server notified: \(serverNotified)")
            }
        }

        private func record(replayed path: Backend.PathTemplate) {
            switch path {
            case .youPortrait, .youUnderstanding, .youNodeByKindByID, .youClaimVerdict, .youSearch, .youSearchSources, .youSourceByKindByID, .sources:
                record(replayedYou: path)
            case .meta: logger.info("401 on /v2/meta: refreshed and replayed once")
            case .diagnostics, .events, .feedback: record(replayedDiagnostics: path)
            case .entries: logger.info("401 on /v2/entries: refreshed and replayed once")
            case .entriesToday, .briefsLatest, .briefsEnabled, .briefByID, .conversation, .guesses, .entryByID,
                 .journalMessages, .threads, .threadByID, .threadReply: record(replayedJournal: path)
            case .authApple, .authGoogle: record(replayedAuth: path)
            case .authRefresh: logger.info("401 on /v2/auth/refresh: refreshed and replayed once")
            case .authSignout: logger.info("401 on /v2/auth/signout: refreshed and replayed once")
            case .guessByID: logger.info("401 on /v2/guesses/:id: refreshed and replayed once")
            case .access, .waitlist, .invitesCheck, .invitesRedeem, .invitesMine, .invitePreview, .account, .podcasts, .episodeByID,
                 .episodeFeedback, .onboardingAnswers, .onboardingComplete, .onboardingReflect, .voiceSpeak, .onboardingDreaming,
                 .sourceConnect, .knowsYou, .sourceConnected, .sourceBatches, .goalsRead:
                record(replayedInvite: path)
            }
        }

        private func record(replayedInvite path: Backend.PathTemplate) {
            switch path {
            case .access: logger.info("401 on /v2/access: refreshed and replayed once")
            case .waitlist: logger.info("401 on /v2/waitlist: refreshed and replayed once")
            case .invitesCheck: logger.info("401 on /v2/invites/check: refreshed and replayed once")
            case .invitesRedeem: logger.info("401 on /v2/invites/redeem: refreshed and replayed once")
            case .invitesMine: logger.info("401 on /v2/invites/mine: refreshed and replayed once")
            case .invitePreview: logger.info("401 on /public/invites/:code: refreshed and replayed once")
            case .account: logger.info("401 on /v2/account: refreshed and replayed once")
            case .podcasts, .episodeByID, .episodeFeedback, .onboardingAnswers, .onboardingComplete, .onboardingReflect, .voiceSpeak, .onboardingDreaming,
                 .goalsRead: record(replayedFirstRun: path)
            case .sourceConnect, .knowsYou, .sourceConnected, .sourceBatches: record(replayedSources: path)
            case .meta, .diagnostics, .events, .feedback, .entries, .entriesToday, .briefsLatest, .briefsEnabled, .briefByID, .conversation, .guesses,
                 .entryByID, .journalMessages, .threads, .threadByID, .threadReply,
                 .authApple, .authGoogle, .authRefresh, .authSignout, .guessByID,
                 .youPortrait, .youUnderstanding, .youNodeByKindByID, .youClaimVerdict, .youSearch, .youSearchSources, .youSourceByKindByID, .sources: break
            }
        }

        private func record(writeFailed item: Session.KeychainItem, status: OSStatus) {
            switch item {
            case .session: logger.error("session item write failed: keychain status \(status)")
            case .signedInBefore: logger.error("signed-in-before flag write failed: keychain status \(status)")
            case .mirror: logger.error("old client mirror write failed: keychain status \(status)")
            case .sessionClear: logger.error("session item delete failed: keychain status \(status)")
            case .pendingInvite: logger.error("pending invite item write failed: keychain status \(status)")
            }
        }

        private func record(legacy outcome: Platform.Bridges.LegacyRefresh) {
            switch outcome {
            case .refreshed: logger.info("old client 401: session refreshed, request retried")
            case .unavailable: logger.info("old client 401: refresh unavailable, nothing signed out")
            case .signedOut: logger.info("old client 401: session ended, signed out")
            }
        }

        private func record(_ event: Outbox) {
            switch event {
            case let .enqueued(operation):
                logger.info("outbox: \(Self.name(operation)) queued")
            case let .drained(sent, failed):
                logger.info("outbox drained: sent \(sent), failed \(failed)")
            case let .sent(operation, attempts, ms):
                logger.info("outbox: \(Self.name(operation)) sent on attempt \(attempts), \(ms) ms")
            case let .retry(operation, code):
                logger.info("outbox: \(Self.name(operation)) will retry after \(Self.name(code))")
            case let .dead(operation, code):
                logger.error("outbox: \(Self.name(operation)) refused: \(Self.name(code))")
            case let .paused(code):
                logger.info("outbox: pass paused: \(Self.name(code))")
            }
        }

        /// The fixed name of an operation: a closed list, never a value from the server.
        private static func name(_ operation: Store.OutboxOperation) -> StaticString {
            switch operation {
            case .sourceConnected: "source.connected"
            case .sourceBatch: "source.batch"
            case .entryCreate: "entry.create"
            case .guessAnswer: "guess.answer"
            case .diagnosticsSend: "diagnostics.send"
            case .onboardingAnswer: "onboarding.answer"
            case .onboardingComplete: "onboarding.complete"
            case .episodeFeedback: "episode.feedback"
            case .youVerdict: "you.verdict"
            case .unknown: "unknown operation"
            }
        }

        /// The fixed name of a failure code: a closed list, never the server's message.
        private static func name(_ code: Store.FailureCode) -> String {
            code.rawValue
        }

        private func record(_ check: Session.InstallCheck) {
            switch check {
            case .alreadyDone: logger.debug("install check: already done")
            case .wipedLeftovers: logger.info("install check: fresh install, leftovers wiped")
            case .keptUpdate: logger.info("install check: update from the old app, nothing wiped")
            case .deferredUntilUnlock: logger.info("install check: deferred until the phone is unlocked")
            }
        }

        private func record(_ problem: Platform.LaunchOptions.Problem) {
            switch problem {
            case .unknownValue(.data): logger.error("launch option -Data: unknown value, using live")
            case .unknownValue(.environment): logger.error("launch option -Environment: unknown value, using production")
            case .unknownValue(.account): logger.error("launch option -Account: unknown value, ignored")
            case .missingValue(.data): logger.error("launch option -Data: no value, using live")
            case .missingValue(.environment): logger.error("launch option -Environment: no value, using production")
            case .missingValue(.account): logger.error("launch option -Account: no value, ignored")
            case .tooLong(.screen): logger.error("launch option -Screen: longer than 64 characters, ignored")
            case .tooLong(.state): logger.error("launch option -State: longer than 64 characters, ignored")
            case .accountNeedsStaging: logger.error("launch option -Account needs -Environment local or staging, ignored")
            }
        }
    }

    /// Keeps events in memory, in order. For tests and previews.
    final class Recorder: Platform.LogSink, @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [Event] = []

        init() {}

        var events: [Event] {
            lock.withLock { recorded }
        }

        func record(_ event: Event) {
            lock.withLock { recorded.append(event) }
        }
    }
}

extension Platform.Log.SystemSink {
    /// The account deletion's lines (PL3.7g.min): fixed words, never the Apple code, a token or an id.
    fileprivate func record(deletion step: Session.DeletionStep) {
        switch step {
        case .cancelledAtApple: logger.info("account deletion: cancelled at apple, nothing sent")
        case .differentAppleAccount: logger.info("account deletion: a different apple account, nothing sent")
        case .appleUnavailable: logger.error("account deletion: apple gave no code, nothing sent")
        case .flagNotKept: logger.error("account deletion: the pending flag couldn't be kept, nothing sent")
        case let .refused(failure): logger.info("account deletion: refused (\(Self.name(failure))), nothing erased")
        case .unsure: logger.info("account deletion: no answer, flag kept for the next launch")
        case .underWay: logger.info("account deletion: under way, erasing the phone")
        case .finished: logger.info("account deletion: the phone is erased")
        case .resumeCleared: logger.info("account deletion: the request never landed, flag cleared")
        case .resumeKept: logger.info("account deletion: the server couldn't be asked, flag kept")
        }
    }

    private static func name(_ failure: Session.DeletionFailure) -> String {
        switch failure {
        case .appleConfirmationRequired: "apple confirmation required"
        case .appleRefused: "apple refused the code"
        case .unavailable: "server unavailable"
        case .rateLimited: "rate limited"
        case .other: "other"
        }
    }
}

/// HOT add-only lease: all seven You doors land together.
/// You doors: fixed templates only; query text and filled parameters never reach the logger.
extension Platform.Log.SystemSink {
    private func record(sentYou path: Backend.PathTemplate, status: Int, ms: Int) {
        switch path {
        case .youPortrait: logger.info("request /v2/you/portrait: status \(status), \(ms) ms")
        case .youUnderstanding: logger.info("request /v2/you/understanding: status \(status), \(ms) ms")
        case .youNodeByKindByID: logger.info("request /v2/you/nodes/:kind/:id: status \(status), \(ms) ms")
        case .youClaimVerdict: logger.info("request /v2/you/claims/:kind/:id/verdict: status \(status), \(ms) ms")
        case .youSearch: logger.info("request /v2/you/search: status \(status), \(ms) ms")
        case .youSearchSources: logger.info("request /v2/you/search/sources: status \(status), \(ms) ms")
        case .youSourceByKindByID: logger.info("request /v2/you/sources/:kind/:id: status \(status), \(ms) ms")
        case .sources: logger.info("request /v2/sources: status \(status), \(ms) ms")
        default: break
        }
    }

    private func record(unknownCodeFromYou path: Backend.PathTemplate) {
        switch path {
        case .youPortrait: logger.error("unknown error code from /v2/you/portrait")
        case .youUnderstanding: logger.error("unknown error code from /v2/you/understanding")
        case .youNodeByKindByID: logger.error("unknown error code from /v2/you/nodes/:kind/:id")
        case .youClaimVerdict: logger.error("unknown error code from /v2/you/claims/:kind/:id/verdict")
        case .youSearch: logger.error("unknown error code from /v2/you/search")
        case .youSearchSources: logger.error("unknown error code from /v2/you/search/sources")
        case .youSourceByKindByID: logger.error("unknown error code from /v2/you/sources/:kind/:id")
        case .sources: logger.error("unknown error code from /v2/sources")
        default: break
        }
    }

    private func record(replayedYou path: Backend.PathTemplate) {
        switch path {
        case .youPortrait: logger.info("401 on /v2/you/portrait: refreshed and replayed once")
        case .youUnderstanding: logger.info("401 on /v2/you/understanding: refreshed and replayed once")
        case .youNodeByKindByID: logger.info("401 on /v2/you/nodes/:kind/:id: refreshed and replayed once")
        case .youClaimVerdict: logger.info("401 on /v2/you/claims/:kind/:id/verdict: refreshed and replayed once")
        case .youSearch: logger.info("401 on /v2/you/search: refreshed and replayed once")
        case .youSearchSources: logger.info("401 on /v2/you/search/sources: refreshed and replayed once")
        case .youSourceByKindByID: logger.info("401 on /v2/you/sources/:kind/:id: refreshed and replayed once")
        case .sources: logger.info("401 on /v2/sources: refreshed and replayed once")
        default: break
        }
    }
}

/// The fixed log lines of the doors that tell us how the app is doing: a report, the events and a note (contract 00 §5a to §5c).
extension Platform.Log.SystemSink {
    private func record(sentDiagnostics path: Backend.PathTemplate, status: Int, ms: Int) {
        switch path {
        case .diagnostics: logger.info("request /v2/diagnostics: status \(status), \(ms) ms")
        case .events: logger.info("request /v2/events: status \(status), \(ms) ms")
        case .feedback: logger.info("request /v2/feedback: status \(status), \(ms) ms")
        default: break
        }
    }

    private func record(unknownCodeFromDiagnostics path: Backend.PathTemplate) {
        switch path {
        case .diagnostics: logger.error("unknown error code from /v2/diagnostics")
        case .events: logger.error("unknown error code from /v2/events")
        case .feedback: logger.error("unknown error code from /v2/feedback")
        default: break
        }
    }

    private func record(replayedDiagnostics path: Backend.PathTemplate) {
        switch path {
        case .diagnostics: logger.info("401 on /v2/diagnostics: refreshed and replayed once")
        case .events: logger.info("401 on /v2/events: refreshed and replayed once")
        case .feedback: logger.info("401 on /v2/feedback: refreshed and replayed once")
        default: break
        }
    }
}

/// First run's and the podcasts' fixed log lines.
extension Platform.Log.SystemSink {
    private func record(sentFirstRun path: Backend.PathTemplate, status: Int, ms: Int) {
        switch path {
        case .podcasts: logger.info("request /v2/podcasts: status \(status), \(ms) ms")
        case .episodeByID: logger.info("request /v2/episodes/:id: status \(status), \(ms) ms")
        case .episodeFeedback: logger.info("request /v2/episodes/:id/feedback: status \(status), \(ms) ms")
        case .onboardingAnswers: logger.info("request /v2/onboarding/answers: status \(status), \(ms) ms")
        case .onboardingComplete: logger.info("request /v2/onboarding/complete: status \(status), \(ms) ms")
        case .onboardingReflect: logger.info("request /v2/onboarding/reflect: status \(status), \(ms) ms")
        case .voiceSpeak: logger.info("request /v2/voice/speak: status \(status), \(ms) ms")
        case .onboardingDreaming: logger.info("request /v2/onboarding/dreaming: status \(status), \(ms) ms")
        case .goalsRead: logger.info("request /v2/goals/read: status \(status), \(ms) ms")
        default: break
        }
    }

    private func record(unknownCodeFromFirstRun path: Backend.PathTemplate) {
        switch path {
        case .podcasts: logger.error("unknown error code from /v2/podcasts")
        case .episodeByID: logger.error("unknown error code from /v2/episodes/:id")
        case .episodeFeedback: logger.error("unknown error code from /v2/episodes/:id/feedback")
        case .onboardingAnswers: logger.error("unknown error code from /v2/onboarding/answers")
        case .onboardingComplete: logger.error("unknown error code from /v2/onboarding/complete")
        case .onboardingReflect: logger.error("unknown error code from /v2/onboarding/reflect")
        case .voiceSpeak: logger.error("unknown error code from /v2/voice/speak")
        case .onboardingDreaming: logger.error("unknown error code from /v2/onboarding/dreaming")
        case .goalsRead: logger.error("unknown error code from /v2/goals/read")
        default: break
        }
    }

    private func record(replayedFirstRun path: Backend.PathTemplate) {
        switch path {
        case .podcasts: logger.info("401 on /v2/podcasts: refreshed and replayed once")
        case .episodeByID: logger.info("401 on /v2/episodes/:id: refreshed and replayed once")
        case .episodeFeedback: logger.info("401 on /v2/episodes/:id/feedback: refreshed and replayed once")
        case .onboardingAnswers: logger.info("401 on /v2/onboarding/answers: refreshed and replayed once")
        case .onboardingComplete: logger.info("401 on /v2/onboarding/complete: refreshed and replayed once")
        case .onboardingReflect: logger.info("401 on /v2/onboarding/reflect: refreshed and replayed once")
        case .voiceSpeak: logger.info("401 on /v2/voice/speak: refreshed and replayed once")
        case .onboardingDreaming: logger.info("401 on /v2/onboarding/dreaming: refreshed and replayed once")
        case .goalsRead: logger.info("401 on /v2/goals/read: refreshed and replayed once")
        default: break
        }
    }
}

/// The invite gate's lines: what a check and a tear came to.
extension Platform.Log.SystemSink {
    private func record(checked outcome: Session.InviteCheckOutcome) {
        switch outcome {
        case .usable: logger.info("invite check: usable")
        case .yours: logger.info("invite check: yours")
        case .alreadyIn: logger.info("invite check: already in")
        case .used: logger.info("invite check: used")
        case .expired: logger.info("invite check: expired")
        case .invalid: logger.info("invite check: invalid")
        case .offline: logger.info("invite check: offline, code kept")
        case .rateLimited: logger.info("invite check: rate limited, code kept")
        case .failed: logger.error("invite check: failed, code kept")
        case .unreadable: logger.error("invite check: unreadable answer, code kept")
        }
    }

    private func record(torn outcome: Session.InviteTearOutcome) {
        switch outcome {
        case .yours: logger.info("invite tear: yours")
        case .used: logger.info("invite tear: used by someone else")
        case .refused: logger.info("invite tear: refused, code dropped")
        case .offline: logger.info("invite tear: offline, code kept")
        case .rateLimited: logger.info("invite tear: rate limited, code kept")
        case .unanswered: logger.error("invite tear: no answer, code and key kept (it may have landed)")
        case .failed: logger.error("invite tear: failed, code kept")
        }
    }
}

// swiftlint:disable:this file_length
