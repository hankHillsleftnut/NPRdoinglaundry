// written by P.gen-ids from backend/src/diagnostics/ids.ts; do not edit;
// run `npm --prefix backend run gen:ids`
//
// The closed id lists a report may name (`Platform.Diagnostics`).
// `Route.init(_:)` lives in `Diagnostics+RouteMapping.swift`.

extension Platform.Diagnostics {
    /// A screen the report may name: Beta 1's screens, the old ones as one id each.
    enum Screen: String, CaseIterable, Codable, Sendable {
        case signIn = "sign_in"
        case inviteGate = "invite_gate"
        case waitlist
        case youreIn = "youre_in"
        case updateRequired = "update_required"
        case journal
        case brief
        case entries
        case entry
        case settings
        case legacyOnboarding = "legacy.onboarding"
        case legacyPodcasts = "legacy.podcasts"
        case legacyGoals = "legacy.goals"
        case legacyYou = "legacy.you"
        case legacySettings = "legacy.settings"
        case firstRun = "first_run"
        case firstEpisode = "first_episode"
        case podcasts
        case goals
        case you
        case firstRunQuestions = "first_run.questions"
        case firstRunPrivacy = "first_run.privacy"
        case firstRunConnect = "first_run.connect"
        case firstRunQuestionsRest = "first_run.questions_rest"
        case firstRunGettingReady = "first_run.getting_ready"
        case firstRunTease = "first_run.tease"
        case firstRunPaywall = "first_run.paywall"
    }

    /// A sheet the report may name.
    enum Sheet: String, CaseIterable, Codable, Sendable {
        case player
        case messageMenu = "message_menu"
        case sendReport = "send_report"
        case shareInvite = "share_invite"
        case saySomething = "say_something"
    }

    /// A named control: its id, never its text.
    enum Control: String, CaseIterable, Codable, Sendable {
        case signInApple = "sign_in.apple"
        case inviteRedeem = "invite.redeem"
        case inviteJoinWaitlist = "invite.join_waitlist"
        case youreInBegin = "youre_in.begin"
        case updateOpenStore = "update.open_store"
        case composerSend = "composer.send"
        case composerMicStart = "composer.mic_start"
        case composerMicStop = "composer.mic_stop"
        case composerMicCancel = "composer.mic_cancel"
        case messageRetry = "message.retry"
        case messageMenu = "message.menu"
        case briefPlay = "brief.play"
        case briefPause = "brief.pause"
        case briefSkipBack = "brief.skip_back"
        case briefSkipForward = "brief.skip_forward"
        case briefScrub = "brief.scrub"
        case briefEnable = "brief.enable"
        case guessRight = "guess.right"
        case guessNotQuite = "guess.not_quite"
        case drawerOpen = "drawer.open"
        case drawerClose = "drawer.close"
        case entriesOpenEntry = "entries.open_entry"
        case entryBack = "entry.back"
        case settingsOpen = "settings.open"
        case reportOpen = "report.open"
        case reportSend = "report.send"
        case reportShakeSwitch = "report.shake_switch"
        case stateTryAgain = "state.try_again"
        case firstRunSend = "first_run.send"
        case firstEpisodePlay = "first_episode.play"
        case firstEpisodeContinue = "first_episode.continue"
        case feedbackOpen = "feedback.open"
        case feedbackSend = "feedback.send"
        case signInGoogle = "sign_in.google"
        case sourceConnect = "source.connect"
    }

    /// Every `/v2` route a report may name, as templates: the backend's closed
    /// list (`fixtures/00/diagnostics.ids.json`; a test holds them equal).
    /// `Backend.PathTemplate` is the subset the app calls so far.
    enum Route: String, CaseIterable, Codable, Sendable {
        case access = "/v2/access"
        case account = "/v2/account"
        case authApple = "/v2/auth/apple"
        case authGoogle = "/v2/auth/google"
        case authRefresh = "/v2/auth/refresh"
        case authSignout = "/v2/auth/signout"
        case briefs = "/v2/briefs"
        case briefsById = "/v2/briefs/:id"
        case briefsEnabled = "/v2/briefs/enabled"
        case briefsLatest = "/v2/briefs/latest"
        case conversation = "/v2/conversation"
        case conversationStream = "/v2/conversation/stream"
        case corrections = "/v2/corrections"
        case correctionsConfirm = "/v2/corrections/confirm"
        case devices = "/v2/devices"
        case devicesByToken = "/v2/devices/:token"
        case diagnostics = "/v2/diagnostics"
        case entitlement = "/v2/entitlement"
        case entries = "/v2/entries"
        case entriesById = "/v2/entries/:id"
        case entriesByIdTook = "/v2/entries/:id/took"
        case entriesToday = "/v2/entries/today"
        case episodesById = "/v2/episodes/:id"
        case episodesByIdClaimsByClaimId = "/v2/episodes/:id/claims/:claimId"
        case episodesByIdFeedback = "/v2/episodes/:id/feedback"
        case events = "/v2/events"
        case feedback = "/v2/feedback"
        case goals = "/v2/goals"
        case goalsRead = "/v2/goals/read"
        case guesses = "/v2/guesses"
        case guessesById = "/v2/guesses/:id"
        case guessesByIdWhy = "/v2/guesses/:id/why"
        case imports = "/v2/imports"
        case importsById = "/v2/imports/:id"
        case importsByIdComplete = "/v2/imports/:id/complete"
        case invitesCheck = "/v2/invites/check"
        case invitesMine = "/v2/invites/mine"
        case invitesRedeem = "/v2/invites/redeem"
        case journalMessages = "/v2/journal/messages"
        case knowsYou = "/v2/knows-you"
        case meta = "/v2/meta"
        case notificationsPreferences = "/v2/notifications/preferences"
        case onboardingAnswers = "/v2/onboarding/answers"
        case onboardingComplete = "/v2/onboarding/complete"
        case onboardingDreaming = "/v2/onboarding/dreaming"
        case onboardingGoals = "/v2/onboarding/goals"
        case onboardingReflect = "/v2/onboarding/reflect"
        case podcasts = "/v2/podcasts"
        case shares = "/v2/shares"
        case sources = "/v2/sources"
        case sourcesByIdBatches = "/v2/sources/:id/batches"
        case sourcesByIdConnect = "/v2/sources/:id/connect"
        case sourcesByIdConnected = "/v2/sources/:id/connected"
        case threads = "/v2/threads"
        case threadsById = "/v2/threads/:id"
        case threadsByIdMessages = "/v2/threads/:id/messages"
        case threadsByIdMessagesByMidReply = "/v2/threads/:id/messages/:mid/reply"
        case voiceSpeak = "/v2/voice/speak"
        case waitlist = "/v2/waitlist"
        case youClaimsByKindByIdVerdict = "/v2/you/claims/:kind/:id/verdict"
        case youNodesByKindById = "/v2/you/nodes/:kind/:id"
        case youPortrait = "/v2/you/portrait"
        case youSearch = "/v2/you/search"
        case youSearchSources = "/v2/you/search/sources"
        case youSourcesByKindById = "/v2/you/sources/:kind/:id"
        case youUnderstanding = "/v2/you/understanding"
    }
}
