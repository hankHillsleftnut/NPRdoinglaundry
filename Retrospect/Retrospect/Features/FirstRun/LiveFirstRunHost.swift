//
//  LiveFirstRunHost.swift
//  FR.b1.root (founder go 28 Oct, pipeline/screens/DECISIONS.md): the first run on the live root, between
//  "begin" and the journal. The questions (ON-3–9) use the live seam the stack built
//  (`platform.firstRun`, FR.b1.data). Privacy (ON-5, which moves on only with its next button) and connect (ON-6) sit in
//  the middle of them (change 44, F150): the first half of the questions, privacy, connect, the rest of the questions.
//  Later bites add getting ready, the tease, the paywall
//  and first home here, in the order `FlowPlan.edges` draws (a DEBUG test pins `Step` to that plan, so there
//  is no second route table). The seam's kept words are the page's `kept` (resume shows them); when the
//  seam is still reading them the canvas waits; when there is no seam (the store couldn't be opened) the
//  store-failed page offers a retry, as the journal's route does. Nothing here names a sample type.
//
import SwiftUI

struct LiveFirstRunHost: View {
    /// The first run's steps the live host has, in the app's order (the names are `FirstRunScreen`'s).
    enum Step: String, CaseIterable {
        /// ON-3–9, the first half (`QuestionsModel.Part.first`).
        case questions
        /// ON-5.
        case privacy
        /// ON-6: the sources (F55: the live host had no row for it, so privacy went straight to getting ready).
        case connect
        /// ON-3–9, the rest (`QuestionsModel.Part.rest`): its last answer finishes the seam's questions.
        case questionsRest
        /// ON-10.
        case gettingReady
        /// ON-11.
        case tease
        /// ON-12: the paywall, when the server requires a plan and the person has none (contract 01 §8); otherwise
        /// the step ends the run at once. Ends the run either way.
        case paywall

        static func next(after step: Step) -> Step? {
            switch step {
            case .questions: .privacy
            case .privacy: .connect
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
        /// question still open starts there; an answer to any later question means privacy and connect were
        /// passed, so the rest of the questions open (and hand straight on when all are answered); otherwise
        /// privacy, the page after the first half.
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
            guard parts.rest.contains(where: { answered.contains($0.key) }) else { return .privacy }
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

        /// F263: whether a source is connected, from a read of the server's sources; nil when the read did not land.
        static func connected(read: Bool, sources: [Flows.ConnectSource]) -> Bool? {
            read ? sources.contains { $0.state == .connected } : nil
        }

        /// F263: whether a step lies past connect, so it needs a connected source to be shown.
        var needsConnectedSource: Bool {
            switch self {
            case .questions, .privacy, .connect: false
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func next(after step: Step) -> Step? {
        Step.next(after: step)
    }

    /// Whether landing on `step` ends the run at once: the paywall step while no paywall is shown, whether the
    /// run reached it after the tease or a relaunch resumed there.
    static func endsRun(at step: Step, paywallShown: Bool) -> Bool {
        step == .paywall && !paywallShown
    }

    /// What the paywall step shows, from what is known of the server's switch (pure, so the branches are tested).
    enum PaywallStep: Equatable {
        /// Not known yet (a relaunch that resumed here): the server is being asked; the canvas meanwhile.
        case asking
        /// The server requires a plan and the person has none: the paywall.
        case page
        /// No plan is required, the person has one, or the server couldn't say in time: the run ends.
        case ends

        static func choose(due: Bool?) -> PaywallStep {
            switch due {
            case nil: .asking
            case true?: .page
            case false?: .ends
            }
        }
    }

    /// PW.purchase: whether the paywall is due, as the server says (`required` and not `active`); nil until asked.
    /// It replaces the build-time switch that kept the paywall out of every first run (audit H1). False whenever
    /// the server's word isn't known within a few seconds, so the run never hangs and never shows a paywall the
    /// server didn't ask for.
    @State private var paywallDue: Bool?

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
                guard step == nil else { return }
                if heard == true {
                    step = Step.afterTease(connected: connected)
                } else if let seam = platform.firstRun, seam.isLoaded {
                    let derived = Step.startStep(teaseHeard: heard, questions: seam.questions, answered: seam.answeredKeys, connected: connected)
                    step = Step.resumeStep(kept: kept, derived: derived, teaseHeard: heard, connected: connected)
                    if step == .gettingReady {
                        // resumed on getting ready: the wait is timed from here, as `advance()` does
                        platform.person?.firstEpisode.beginWaiting()
                    }
                }
            }
            // B20: every page the run lands on is kept, so the next launch (or a rebuilt host) opens exactly here
            .onChange(of: step) { _, new in
                guard let new else { return }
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
                    LivePrivacyVisit(onAdvance: { advance() }, onBack: {
                        cameBack = true
                        step = .questions
                    })
                case .connect:
                    if let connect = platform.person?.connectData {
                        ConnectPageContainer(
                            data: connect,
                            onDone: { _ in advance() },
                            onBack: { step = .privacy }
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
                    paywallStep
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

    /// ON-12, by the server's switch: the paywall, the canvas while the server is asked, or the end of the run.
    @ViewBuilder
    private var paywallStep: some View {
        if PaywallStep.choose(due: paywallDue) == .page, let paywall = platform.person?.paywall {
            // change 49 (F223): pulled up behind the collapsing sheet
            LivePaywallVisit(paywall: paywall, tease: Self.paywallTease(for: platform.person?.firstEpisode.state), onDone: onDone)
                .transition(reduceMotion ? .opacity : .identity)
        } else if PaywallStep.choose(due: paywallDue) == .asking {
            // a relaunch after the tease resumes here: the server is asked (a few seconds at most), then the step is drawn
            RColor.backgroundCanvas
                .ignoresSafeArea()
                .task { paywallDue = await isPaywallDue() }
        } else {
            // no paywall this time: the run ends here
            RColor.backgroundCanvas
                .ignoresSafeArea()
                .task { onDone() }
        }
    }

    /// The server's word on the paywall; false with no person, or when it isn't known in time.
    private func isPaywallDue() async -> Bool {
        await platform.person?.paywall.paywallDue() ?? false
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
        // the server's word on the paywall is asked for now, so it is there when the tease ends
        platform.person?.paywall.prepareGate()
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
            // asked for when the tease began, so this is normally there already; a few seconds at most, else no paywall
            let due = await isPaywallDue()
            paywallDue = due
            step = .tease
            // with no paywall there is no mini player to collapse into: the run fades on
            if reduceMotion || tease?.sheet == nil || Self.endsRun(at: .paywall, paywallShown: due) {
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

    /// Reads the kept answers again; the questions open only once the read succeeds.
    private func retryRead() {
        guard let seam = platform.firstRun else { return }
        Task { await seam.open() }
    }
}

/// A fresh model for each visit, kept until the privacy page leaves.
private struct LivePrivacyVisit: View {
    let onAdvance: () -> Void
    let onBack: () -> Void
    @State private var model: PrivacyModel?

    var body: some View {
        if let model {
            PrivacyPage(model: model, progress: PrivacyModel.progress)
        } else {
            RColor.backgroundCanvas
                .ignoresSafeArea()
                .onAppear {
                    model = PrivacyModel(
                        readAloud: TimedReadAloud(clock: ContinuousClock()),
                        onAdvance: onAdvance,
                        onBack: onBack
                    )
                }
        }
    }
}

/// The paywall on the person's live provider (StoreKit and the server): a confirmed plan moves on; no back.
private struct LivePaywallVisit: View {
    let paywall: any Flows.Paywall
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
                    model = PaywallModel(paywall: paywall, tease: tease, onDone: { _ in onDone() })
                }
        }
    }
}
