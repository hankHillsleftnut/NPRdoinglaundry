// P.split.app: the map from a `Backend.PathTemplate` (the doors the app calls) to the report's `Route`
// (the backend's closed list, `DiagnosticsIds.generated.swift`). A door bite adds its case here and its id
// there; `Diagnostics.swift` is not touched.

extension Platform.Diagnostics.Route {
    init(_ path: Backend.PathTemplate) {
        self = switch path {
        case .youPortrait, .youUnderstanding, .youNodeByKindByID, .youClaimVerdict, .youSearch, .youSearchSources, .youSourceByKindByID,
             .sources: Self.you(path)
        case .meta: .meta
        case .diagnostics, .events, .feedback: Self.aboutTheApp(path)
        case .entries: .entries
        case .entriesToday, .briefsLatest, .briefsEnabled, .briefByID, .conversation, .guesses, .entryByID,
             .journalMessages, .threads, .threadByID, .threadReply: Self.journal(path)
        case .authApple, .authGoogle: path == .authApple ? .authApple : .authGoogle
        case .authRefresh: .authRefresh
        case .authSignout: .authSignout
        case .guessByID: .guessesById
        case .access, .waitlist, .invitesCheck, .invitesRedeem, .invitesMine, .invitePreview, .account, .podcasts, .episodeByID,
             .episodeFeedback, .onboardingAnswers, .onboardingComplete, .onboardingReflect, .voiceSpeak, .onboardingDreaming,
             .sourceConnect, .knowsYou, .sourceConnected, .sourceBatches, .goalsRead:
            Self.gate(path)
        }
    }

    /// The doors that tell us how the app is doing (contract 00 §5a to §5c), kept apart so each switch stays small.
    private static func aboutTheApp(_ path: Backend.PathTemplate) -> Self {
        switch path {
        case .events: .events
        case .feedback: .feedback
        default: .diagnostics
        }
    }

    private static func you(_ path: Backend.PathTemplate) -> Self {
        switch path {
        case .youPortrait: .youPortrait
        case .youUnderstanding: .youUnderstanding
        case .youNodeByKindByID: .youNodesByKindById
        case .youClaimVerdict: .youClaimsByKindByIdVerdict
        case .youSearch: .youSearch
        case .youSearchSources: .youSearchSources
        case .youSourceByKindByID: .youSourcesByKindById
        case .sources: .sources
        default: preconditionFailure("not a You door")
        }
    }

    /// The journal's doors, kept apart so each switch stays small.
    private static func journal(_ path: Backend.PathTemplate) -> Self {
        switch path {
        case .entriesToday: .entriesToday
        case .briefsLatest: .briefsLatest
        case .briefsEnabled: .briefsEnabled
        case .briefByID: .briefsById
        case .conversation: .conversation
        case .guesses: .guesses
        case .entryByID: .entriesById
        case .journalMessages, .threads, .threadByID, .threadReply: threads(path)
        default: preconditionFailure("not a journal door: \(path.rawValue)")
        }
    }

    /// The threads doors (24b), kept apart so each switch stays small.
    private static func threads(_ path: Backend.PathTemplate) -> Self {
        switch path {
        case .journalMessages: .journalMessages
        case .threads: .threads
        case .threadByID: .threadsById
        case .threadReply: .threadsByIdMessagesByMidReply
        default: preconditionFailure("not a threads door: \(path.rawValue)")
        }
    }

    /// First run's and the podcasts' doors (FR.doors), kept apart so each switch stays small.
    private static func firstRun(_ path: Backend.PathTemplate) -> Self {
        switch path {
        case .podcasts: .podcasts
        case .episodeByID: .episodesById
        case .episodeFeedback: .episodesByIdFeedback
        case .onboardingAnswers: .onboardingAnswers
        case .onboardingComplete: .onboardingComplete
        case .onboardingReflect: .onboardingReflect
        case .voiceSpeak: .voiceSpeak
        case .onboardingDreaming: .onboardingDreaming
        case .goalsRead: .goalsRead
        default: preconditionFailure("not a first-run door: \(path.rawValue)")
        }
    }

    /// The sources' and knows-you's doors (CN.google), kept apart so each switch stays small.
    private static func sourcesDoor(_ path: Backend.PathTemplate) -> Self {
        switch path {
        case .sources: .sources
        case .sourceConnect: .sourcesByIdConnect
        case .knowsYou: .knowsYou
        case .sourceConnected: .sourcesByIdConnected
        case .sourceBatches: .sourcesByIdBatches
        default: preconditionFailure("not a sources door: \(path.rawValue)")
        }
    }

    /// The sign-in gate's doors, kept apart so each switch stays small. A door
    /// outside the gate never reaches here (`init` sends only these, and hands first run's on to `firstRun`).
    private static func gate(_ path: Backend.PathTemplate) -> Self {
        switch path {
        case .access: .access
        case .waitlist: .waitlist
        case .invitesCheck: .invitesCheck
        case .invitesRedeem: .invitesRedeem
        case .invitesMine: .invitesMine
        // Not a `/v2` route, so a report never names it: the client records nothing for it.
        case .invitePreview: .invitesCheck
        // Listed since DG.ids-00; still never recorded (`Backend.unrecordedPaths`: the report would outlive the account).
        case .account: .account
        case .podcasts, .episodeByID, .episodeFeedback, .onboardingAnswers, .onboardingComplete, .onboardingReflect, .voiceSpeak, .onboardingDreaming,
             .goalsRead: firstRun(path)
        case .sourceConnect, .knowsYou, .sourceConnected, .sourceBatches: sourcesDoor(path)
        case .meta, .diagnostics, .events, .feedback, .entries, .entriesToday, .briefsLatest, .briefsEnabled, .briefByID, .conversation, .guesses, .entryByID,
             .journalMessages, .threads, .threadByID, .threadReply,
             .authApple, .authGoogle, .authRefresh, .authSignout, .guessByID,
             .youPortrait, .youUnderstanding, .youNodeByKindByID, .youClaimVerdict, .youSearch, .youSearchSources, .youSourceByKindByID, .sources:
            preconditionFailure("not a gate door: \(path.rawValue)")
        }
    }
}
