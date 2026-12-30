//
//  LiveFirstRunHost.swift
//  FR.b1.root (founder go 28 Oct, pipeline/screens/DECISIONS.md): the first run on the live root, between
//  "begin" and the journal. The questions (ON-3–9) use the live seam the stack built
//  (`platform.firstRun`, FR.b1.data). Privacy (ON-5, which moves on only with "i agree") comes first (App Review
//  5.1.2(i), 29 Dec: every answer is sent to the server and on to the named companies, so the agreement comes before
//  the first question; it sat after the first half, change 44, F150). Connect (ON-6) stays in the middle of the
//  questions: privacy, the first half of the questions, connect, the rest of the questions.
//  Later bites add getting ready, the tease, the paywall
//  and first home here, in the order `FlowPlan.edges` draws (a DEBUG test pins `Step` to that plan, so there
//  is no second route table). The seam's kept words are the page's `kept` (resume shows them); when the
//  seam is still reading them the canvas waits; when there is no seam (the store couldn't be opened) the
//  store-failed page offers a retry, as the journal's route does. Nothing here names a sample type.
//  App Review 5.1.2(i) (29 Dec): privacy's "i agree" is kept on the phone (`PersonFlags.aiConsent`, the list's version
//  and the date), and a run that resumes past privacy without the current version agreed to (an older build's "next",
//  or a changed list) opens privacy first and returns to its page once agreed (`Step.consentGate`).
//
import SwiftUI

struct LiveFirstRunHost: View {
    /// The first run's steps the live host has, in the app's order (the names are `FirstRunScreen`'s).
    enum Step: String, CaseIterable {
        /// ON-5: the agreement, before any answer leaves the phone (App Review 5.1.2(i)).
        case privacy
        /// ON-3–9, the first half (`QuestionsModel.Part.first`).
        case questions
        /// ON-6: the sources (F55: the live host had no row for it).
        case connect
        /// ON-3–9, the rest (`QuestionsModel.Part.rest`): its last answer finishes the seam's questions.
        case questionsRest
        /// ON-10.
        case gettingReady
        /// ON-11.
        case tease
        /// ON-12: fixed prices that charge nothing (FR.b6.paywall). Ends the run.
        case paywall

        static func next(after step: Step) -> Step? {
            switch step {
            case .privacy: .questions
            case .questions: .connect
            case .connect: .questionsRest
            case .questionsRest: .gettingReady
            case .gettingReady: .tease
            case .tease: .paywall
            case .paywall: nil
            }
        }

        /// Where the host starts: a relaunch after the tease lands on the paywall and never replays the questions.
        /// `true` is the person's tease-heard marker (FR.b5.tease); `false` and unreadable (nil) start among the
        /// questions, worked out from the answers the seam already keeps (nothing else is stored): a first-half
        /// question still open starts there; an answer to any later question means connect was passed, so the
        /// rest of the questions open (and hand straight on when all are answered); otherwise connect, the page
        /// after the first half. Privacy is never worked out from the answers: it opens first for anyone who has
        /// not agreed (`consentGate`), which is everyone new.
        /// F263: connecting is required, so a relaunch never lands past connect without a connected source: anywhere
        /// after connect (the rest, or the paywall) opens connect instead. `connected` nil is "couldn't tell" (offline, no
        /// person yet, a failed read): before the tease that opens connect, whose page reads the sources again; after the
        /// tease it never sends a person back (`afterTease`).
        @MainActor
        static func startStep(
            teaseHeard: Bool?, questions: [Flows.FirstRunQuestion], answered: Set<Flows.QuestionKey>, connected: Bool?
        ) -> Step {
            if teaseHeard == true {
                return afterTease(connected: connected)
            }
            let connected = connected ?? false
            let parts = QuestionsModel.parts(of: questions)
            if parts.first.contains(where: { !answered.contains($0.key) }) || parts.rest.isEmpty {
                return .questions
            }
            guard parts.rest.contains(where: { answered.contains($0.key) }) else { return .connect }
            return connected ? .questionsRest : .connect
        }

        /// Where a person who heard the tease starts: the paywall, unless the sources were read and none is connected
        /// (F263). Unknown keeps the paywall: they connected to get this far, and connect would walk the tail again.
        static func afterTease(connected: Bool?) -> Step {
            connected == false ? .connect : .paywall
        }

        /// B20 (founder's phone, 16 Nov: after connecting Google he was back on question 1, then privacy and connect
        /// again): the page the person was on is kept on the phone (`PersonFlags.firstRunStep`) every time it changes,
        /// and whenever the host is built again (a relaunch mid-onboarding, the app coming back from the background
        /// after iOS dropped it, the root rebuilding the first run under the sign-in sheet) it opens exactly there.
        /// `kept` is that page's name; `derived` is `startStep`'s answer from the kept answers, used when nothing was
        /// kept (a build before this one) or the name is not a step. Three things still win over the kept page:
        /// a heard tease (the paywall, as before); a first-half question that is open again (a refused answer: the
        /// questions, where its words wait); and F263, a page past connect when the sources were read and none is
        /// connected (connect). "Couldn't tell" (offline) trusts the kept page: they connected to get there.
        /// The tease is rebuilt from getting ready, which shows it again when the episode is ready.
        @MainActor
        static func resumeStep(kept: String?, derived: Step, teaseHeard: Bool?, connected: Bool?) -> Step {
            if teaseHeard == true {
                return afterTease(connected: connected)
            }
            guard let kept = kept.flatMap(Step.init(rawValue:)), derived != .questions else { return derived }
            let step: Step = kept == .tease ? .gettingReady : kept
            return step.needsConnectedSource && connected == false ? .connect : step
        }

        /// App Review 5.1.2(i): whether the agreement kept on the phone is to the list as it stands now. None kept, an
        /// unreadable store and an older version of the list are all "not agreed".
        @MainActor
        static func hasAgreed(_ kept: Store.PersonFlags.AIConsent?, version: Int = PrivacyModel.consentVersion) -> Bool {
            kept?.version == version
        }

        /// App Review 5.1.2(i): nobody is shown a page past privacy without having agreed. `show` is the page to open:
        /// privacy in place of any later page while there is no agreement; `after` is then the page to return to
        /// once they agree, so a person who was mid-run on an older build (whose privacy page had "next") agrees and
        /// carries on exactly where they were. Pages up to privacy, and everyone who agreed, pass unchanged.
        static func consentGate(_ step: Step, agreed: Bool) -> (show: Step, after: Step?) {
            guard !agreed, let privacy = allCases.firstIndex(of: .privacy), let place = allCases.firstIndex(of: step), place > privacy
            else { return (step, nil) }
            return (.privacy, step)
        }

        /// F263: whether a source is connected, from a read of the server's sources; nil when the read did not land.
        static func connected(read: Bool, sources: [Flows.ConnectSource]) -> Bool? {
            read ? sources.contains { $0.state == .connected } : nil
        }

        /// F263: whether a step lies past connect, so it needs a connected source to be shown.
        var needsConnectedSource: Bool {
            switch self {
            case .privacy, .questions, .connect: false
            case .questionsRest, .gettingReady, .tease, .paywall: true
            }
        }
    }

    /// What the host shows for the seam it finds (pure, so the branches are tested).
    enum Content: Equatable {
        /// No seam: the person's store could not be opened; the retry page.
        case storeFailed
        /// The seam could not read the kept answers: the same retry page (it reads again), never the first question.
        case readFailed
        /// The seam is still reading the kept answers: the canvas.
        case loading
        /// The questions.
        case questions

        @MainActor static func choose(seam: LiveFirstRunData?) -> Content {
            guard let seam else { return .storeFailed }
            guard !seam.readFailed else { return .readFailed }
            return seam.isLoaded ? .questions : .loading
        }
    }

    /// The first run is over: the root marks it done and shows the journal.
    let onDone: () -> Void
    @Environment(Platform.AppEnvironment.self) private var platform
    /// nil until the tease-heard marker has been read (the canvas shows meanwhile).
    @State private var step: Step?
    @State private var cameBack = false
    @State private var tease: TeaseModel?
    /// App Review 5.1.2(i): the page privacy stands in front of (`Step.consentGate`); "i agree" returns there.
    @State private var returnAfterAgreeing: Step?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func next(after step: Step) -> Step? {
        Step.next(after: step)
    }

    /// Audit H1: whether landing on `step` ends the run at once: the paywall step while no paywall is shown, whether the
    /// run reached it after the tease or a relaunch resumed there.
    static func endsRun(at step: Step, paywallShown: Bool = Flows.paywallInFirstRun) -> Bool {
        step == .paywall && !paywallShown
    }

    /// Change 49 (F276, 49-D): the tease's sheet is collapsing into the paywall's mini player.
    @State private var handingOver = false

    var body: some View {
        content
            // behind the keyboard and the home indicator too: the keyboard's rounded corners would show the window's white (F48)
            .background(RColor.backgroundCanvas.ignoresSafeArea(.all, edges: .all))
            // change 49 (F276, 49-D): one continuous move, the sheet into the paywall's mini player, the paywall
            // pulled up behind it
            .firstEpisodeCollapse(active: handingOver) {
                if let sheet = tease?.sheet {
                    PlayerSheetScreen { PlayerSheet(model: sheet) }
                }
            } landed: {
                handingOver = false
            }
            // a haptic as the run moves to its next page (F51); not for the first page appearing
            .sensoryFeedback(trigger: step) { old, new in
                old != nil && new != nil ? RHaptic.select : nil
            }
            // again once the seam has read the kept answers: where a relaunch starts depends on them
            .task(id: platform.firstRun?.isLoaded) {
                guard step == nil else { return }
                let heard = await platform.personFlags?.teaseHeard()
                // F263: read the sources before choosing, so a relaunch never lands past connect without one;
                // nil (offline, no person yet, a failed read) is "can't tell", which never sends a heard person back
                let connected = await hasConnectedSource()
                // B20: the page the person was on when the host was last up, kept on the phone
                let kept = await platform.personFlags?.firstRunStep()
                // App Review 5.1.2(i): the agreement to the named companies, as kept on the phone
                let agreed = await Step.hasAgreed(platform.personFlags?.aiConsent())
                guard step == nil else { return }
                let resumed: Step
                if heard == true {
                    resumed = Step.afterTease(connected: connected)
                } else if let seam = platform.firstRun, seam.isLoaded {
                    let derived = Step.startStep(teaseHeard: heard, questions: seam.questions, answered: seam.answeredKeys, connected: connected)
                    resumed = Step.resumeStep(kept: kept, derived: derived, teaseHeard: heard, connected: connected)
                } else {
                    return
                }
                // nobody opens past privacy without having agreed: privacy first, then back to where they were
                let gate = Step.consentGate(resumed, agreed: agreed)
                returnAfterAgreeing = gate.after
                step = gate.show
                if gate.show == .gettingReady {
                    // resumed on getting ready: the wait is timed from here, as `advance()` does
                    platform.person?.firstEpisode.beginWaiting()
                }
            }
            // B20: every page the run lands on is kept, so the next launch (or a rebuilt host) opens exactly here
            .onChange(of: step) { _, new in
                // privacy standing in front of a later page is not where the person is: their own page stays kept
                guard let new, returnAfterAgreeing == nil else { return }
                let flags = platform.personFlags
                Task { await flags?.keepFirstRunStep(new.rawValue) }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch Content.choose(seam: platform.firstRun) {
        case .questions:
            if let seam = platform.firstRun, let current = step {
                switch current {
                case .questions:
                    QuestionsPageContainer(
                        data: seam, part: .first, kept: seam.kept, cameBack: cameBack, seamFinished: seam.completeQueued,
                        refused: seam.refused,
                        onDone: { advance() }
                    )
                    .accessibilityIdentifier("firstrun.questions")
                case .privacy:
                    // the first page of the run: no way back (the ticket before it is spent)
                    LivePrivacyVisit(onAdvance: { agreed() })
                case .connect:
                    if let connect = platform.person?.connectData {
                        ConnectPageContainer(
                            data: connect,
                            onDone: { _ in advance() },
                            onBack: {
                                // back to the first half, open on its last question with its words
                                cameBack = true
                                step = .questions
                            }
                        )
                        .accessibilityIdentifier("firstrun.connect")
                    } else {
                        StoreFailedView { platform.retryOpeningStore() }
                    }
                case .questionsRest:
                    // its own branch, so the page and its model are new; back on its first question returns to connect
                    QuestionsPageContainer(
                        data: seam, part: .rest, kept: seam.kept, seamFinished: seam.completeQueued, refused: seam.refused,
                        onBack: { step = .connect },
                        onDone: { advance() }
                    )
                    .accessibilityIdentifier("firstrun.questionsRest")
                case .gettingReady, .tease:
                    // one identity for both steps: getting ready stays mounted under the tease, so nothing typed
                    // there is lost when the sheet rises
                    gettingReady(seam: seam)
                case .paywall:
                    if !Self.endsRun(at: .paywall) {
                        // change 49 (F223): pulled up behind the collapsing sheet
                        LivePaywallVisit(tease: Self.paywallTease(for: platform.person?.firstEpisode.state), onDone: onDone)
                            .transition(reduceMotion ? .opacity : .identity)
                    } else {
                        // audit H1: no paywall until real purchases land; the run ends here (a relaunch after the tease
                        // lands here too, so it ends at once)
                        RColor.backgroundCanvas
                            .ignoresSafeArea()
                            .task { onDone() }
                    }
                }
            } else {
                RColor.backgroundCanvas.ignoresSafeArea()
            }
        case .loading:
            // the kept answers are being read: the canvas, never the first question for a person who is past it. The seam is
            // opened once, by the environment with the store (`AppEnvironment.openJournal`); the host only waits on it, so a
            // second read can never land over a newer one (an answer typed meanwhile)
            RColor.backgroundCanvas.ignoresSafeArea()
        case .readFailed:
            StoreFailedView { retryRead() }
        case .storeFailed:
            StoreFailedView { platform.retryOpeningStore() }
        }
    }

    @ViewBuilder
    private func gettingReady(seam: LiveFirstRunData) -> some View {
        if let episode = platform.person?.firstEpisode {
            GettingReadyPageContainer(
                firstRun: seam, episode: episode, dreaming: platform.person?.dreaming as (any Flows.Dreaming)? ?? NoDreaming(),
                listening: seam.listening(for: .thisWeek), kept: seam.kept[.thisWeek],
                onAnswered: { _, _ in },
                onReady: { gettingReadyFinished(episode: episode) },
                onLeave: { onDone() },
                // the ear is off from the moment the tease starts, behind the player too
                listeningPaused: tease != nil
            )
            .accessibilityIdentifier("firstrun.gettingReady")
            .accessibilityHidden(tease?.sheet != nil)
            .disabled(tease?.sheet != nil)
            .overlay {
                if let tease, let sheet = tease.sheet {
                    PlayerSheetScreen { PlayerSheet(model: sheet) }
                        .accessibilityElement(children: .contain)
                        .accessibilityAddTraits(.isModal)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom))
                }
            }
            .animation(reduceMotion ? RMotion.standard(RNumber.motionDurationFast) : RMotion.sheet, value: tease?.sheet != nil)
            .onDisappear { tease?.pageLeft() }
        } else {
            StoreFailedView { platform.retryOpeningStore() }
        }
    }

    /// The episode is ready: it rises as the tease; with no audio the tease is skipped, never a dead play button.
    private func gettingReadyFinished(episode: LiveFirstEpisode) {
        guard step == .gettingReady, tease == nil else { return }
        guard case let .ready(item, title, _) = episode.state, let podcasts = platform.person?.podcastsData,
              let playback = platform.playback
        else {
            teaseFinished()
            return
        }
        step = .tease
        let model = TeaseModel(
            episodeID: item.id, title: title, podcasts: podcasts, playback: playback, onEnded: { teaseFinished() }
        )
        tease = model
        Task { await model.load() }
    }

    /// The tease is over (or skipped): best-effort mark, then on (to the paywall).
    private func teaseFinished() {
        let flags = platform.personFlags
        Task {
            _ = await flags?.markTeaseHeard()
            step = .tease
            // with no paywall (audit H1) there is no mini player to collapse into: the run fades on
            if reduceMotion || tease?.sheet == nil || Self.endsRun(at: .paywall) {
                withAnimation(RMotion.standard(RNumber.motionDurationFast)) { advance() }
            } else {
                // change 49 (F276, 49-D): the page changes under the held sheet with no animation of its own; the
                // collapse is the one move
                var instant = Transaction()
                instant.disablesAnimations = true
                withTransaction(instant) {
                    handingOver = true
                    advance()
                }
            }
        }
    }

    /// The tease line for the paywall's mini-player: the first episode's title and length when it is ready, else plain words.
    static func paywallTease(title: String?, durationSeconds: Int?) -> PaywallModel.Tease {
        guard let title, !title.isEmpty else {
            return PaywallModel.Tease(title: "your first episode", subline: "your first episode", progress: 10.0 / 100.0)
        }
        let length = Double(durationSeconds ?? 0)
        let progress = length > 0 ? min(1, TeaseModel.teaseLength / length) : 10.0 / 100.0
        return PaywallModel.Tease(title: title, subline: "your first episode", progress: progress)
    }

    private static func paywallTease(for state: Flows.FirstEpisodeState?) -> PaywallModel.Tease {
        if case let .ready(_, title, duration)? = state {
            return paywallTease(title: title, durationSeconds: duration)
        }
        return paywallTease(title: nil, durationSeconds: nil)
    }

    /// F263: whether a source is connected, as the server's sources say now; nil when that can't be read (no person,
    /// offline, a failed read).
    private func hasConnectedSource() async -> Bool? {
        guard let connect = platform.person?.connectData else { return nil }
        let read = await connect.refreshed()
        return Step.connected(read: read, sources: connect.sources)
    }

    private func advance() {
        guard let current = step else { return }
        if let next = Self.next(after: current) {
            if next == .gettingReady {
                // the wait is timed from here, not from when the person stack was built
                platform.person?.firstEpisode.beginWaiting()
            }
            step = next
        } else {
            onDone()
        }
    }

    /// "i agree" (App Review 5.1.2(i)): the version of the companies' list agreed to is kept on the phone with the
    /// date, then the run moves on: back to the page privacy stood in front of, when there was one, else to the next
    /// page. A write that fails does not hold the person: the next launch finds no agreement and asks again.
    private func agreed() {
        let flags = platform.personFlags
        Task {
            _ = await flags?.keepAIConsent(version: PrivacyModel.consentVersion)
            guard step == .privacy else { return }
            guard let back = returnAfterAgreeing else {
                advance()
                return
            }
            returnAfterAgreeing = nil
            if back == .gettingReady {
                // the wait is timed from here, as `advance()` does
                platform.person?.firstEpisode.beginWaiting()
            }
            step = back
        }
    }

    /// Reads the kept answers again; the questions open only once the read succeeds.
    private func retryRead() {
        guard let seam = platform.firstRun else { return }
        Task { await seam.open() }
    }
}

/// A fresh model for each visit, kept until the privacy page leaves. The root shows it too (`NewAppRoot.Screen.agreement`).
/// App Review 5.1.1(v): the visit also makes the two ways out the page offers after "not now", the way the settings
/// page makes them (`LiveSettingsHub`): the same live sign-out flow and the same protected deletion, never a second path.
struct LivePrivacyVisit: View {
    let onAdvance: () -> Void
    @Environment(Platform.AppEnvironment.self) private var platform
    @Environment(\.accountLeaving) private var accountLeaving
    @State private var model: PrivacyModel?
    @State private var flow: LiveSignOutFlow?
    @State private var deletion: AccountDeletionModel?
    @State private var storedProvider: Session.Provider = .unknown

    /// The account's own word once it has loaded, else the session's (as the settings page reads it).
    private var signedInWith: Backend.Account.SignedInWith {
        if let known = platform.person?.accountData.state.account?.signedInWith, known != .unknown {
            return known
        }
        return Backend.Account.SignedInWith(rawValue: storedProvider.rawValue) ?? .unknown
    }

    private var wayOut: PrivacyWayOut {
        PrivacyWayOut(
            signOut: flow, provider: AccountSettingsPage.provider(for: signedInWith), deletion: deletion,
            deleteAsksApple: PrivacyWayOut.asksApple(account: platform.person?.accountData.state.account, signedInWith: signedInWith)
        )
    }

    var body: some View {
        if let model {
            PrivacyPage(model: model, progress: PrivacyModel.progress, wayOut: wayOut)
                .task(id: platform.person.map(ObjectIdentifier.init)) { await makeWayOut() }
        } else {
            RColor.backgroundCanvas
                .ignoresSafeArea()
                .onAppear {
                    model = PrivacyModel(
                        readAloud: TimedReadAloud(clock: ContinuousClock()),
                        onAdvance: onAdvance
                    )
                }
        }
    }

    /// Both flows for the person signed in now, in the settings page's order: the deletion first (its dialog names the
    /// provider), then the sign-out flow, which reads how many entries haven't sent. A deletion on its way keeps its model
    /// through the erase, which takes the person away before the goodbye.
    private func makeWayOut() async {
        if platform.person == nil, deletion?.state == .deleting || deletion?.state == .goodbye {
            return
        }
        flow = nil
        deletion = nil
        storedProvider = .unknown
        guard let person = platform.person else { return }
        let credentials = await platform.session.signedInCredentials
        guard !Task.isCancelled, platform.person === person else { return }
        storedProvider = credentials?.provider ?? .unknown
        let made = AccountDeletionModel.make(platform: platform)
        deletion = made
        // the root stays when the erase takes this page away: it shows the goodbye from the model
        accountLeaving(made)
        let signOut = await LiveSignOutFlow.make(platform: platform)
        guard !Task.isCancelled, platform.person === person else { return }
        flow = signOut
        await person.accountData.load()
    }
}

/// The paywall: fixed prices that charge nothing; either button moves on, no back.
private struct LivePaywallVisit: View {
    let tease: PaywallModel.Tease
    let onDone: () -> Void
    @State private var model: PaywallModel?

    var body: some View {
        if let model {
            PaywallPage(model: model)
        } else {
            RColor.backgroundCanvas
                .ignoresSafeArea()
                .task {
                    model = PaywallModel(paywall: FixedPricePaywall(), tease: tease, onDone: { _ in onDone() })
                }
        }
    }
}
