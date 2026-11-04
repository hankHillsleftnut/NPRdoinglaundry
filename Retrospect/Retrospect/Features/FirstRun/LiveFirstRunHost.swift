//
//  LiveFirstRunHost.swift
//  FR.b1.root (founder go 28 Oct, pipeline/screens/DECISIONS.md): the first run on the live root, between
//  "begin" and the journal. The questions (ON-3–9) use the live seam the stack built
//  (`platform.firstRun`, FR.b1.data), then privacy (ON-5) advances silently after 8 s or a tap.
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
        /// ON-3–9.
        case questions
        /// ON-5.
        case privacy
        /// ON-10.
        case gettingReady
        /// ON-11.
        case tease

        static func next(after step: Step) -> Step? {
            switch step {
            case .questions: .privacy
            case .privacy: .gettingReady
            case .gettingReady: .tease
            case .tease: nil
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
    @State private var step: Step = .questions
    @State private var cameBack = false
    @State private var tease: TeaseModel?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func next(after step: Step) -> Step? {
        Step.next(after: step)
    }

    var body: some View {
        switch Content.choose(seam: platform.firstRun) {
        case .questions:
            if let seam = platform.firstRun {
                switch step {
                case .questions:
                    QuestionsPageContainer(
                        data: seam, kept: seam.kept, cameBack: cameBack, seamFinished: seam.completeQueued, refused: seam.refused,
                        onDone: { advance() }
                    )
                    .accessibilityIdentifier("firstrun.questions")
                case .privacy:
                    LivePrivacyVisit(onAdvance: { advance() }, onBack: {
                        cameBack = true
                        step = .questions
                    })
                case .gettingReady, .tease:
                    // one identity for both steps: getting ready stays mounted under the tease, so nothing typed
                    // there is lost when the sheet rises
                    gettingReady(seam: seam)
                }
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
                firstRun: seam, episode: episode, listening: seam.listening(for: .thisWeek), kept: seam.kept[.thisWeek],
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

    /// The tease is over (or skipped): best-effort mark, then on (to the journal until the paywall step exists).
    private func teaseFinished() {
        let flags = platform.personFlags
        Task {
            _ = await flags?.markTeaseHeard()
            step = .tease
            advance()
        }
    }

    private func advance() {
        if let next = Self.next(after: step) {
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
