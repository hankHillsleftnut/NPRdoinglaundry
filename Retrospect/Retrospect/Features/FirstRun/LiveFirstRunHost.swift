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
        /// ON-12: fixed prices that charge nothing (FR.b6.paywall). Ends the run.
        case paywall

        static func next(after step: Step) -> Step? {
            switch step {
            case .questions: .privacy
            case .privacy: .paywall
            case .paywall: nil
            }
        }

        /// Where the host starts: a relaunch after the tease lands on the paywall and never replays the questions.
        /// `true` is the person's tease-heard marker (FR.b5.tease); `false` and unreadable (nil) start at the questions.
        static func startStep(teaseHeard: Bool?) -> Step {
            teaseHeard == true ? .paywall : .questions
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

    static func next(after step: Step) -> Step? {
        Step.next(after: step)
    }

    var body: some View {
        switch Content.choose(seam: platform.firstRun) {
        case .questions:
            if let seam = platform.firstRun {
                switch step {
                case .questions:
                    QuestionsPageContainer(data: seam, kept: seam.kept, cameBack: cameBack, seamFinished: seam.completeQueued, refused: seam.refused, onDone: { advance() })
                        .accessibilityIdentifier("firstrun.questions")
                case .privacy:
                    LivePrivacyVisit(onAdvance: { advance() }, onBack: {
                        cameBack = true
                        step = .questions
                    })
                case .paywall:
                    LivePaywallVisit(onDone: onDone)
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

    private func advance() {
        if let next = Self.next(after: step) {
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

/// The paywall: fixed prices that charge nothing; either button moves on, no back.
private struct LivePaywallVisit: View {
    let onDone: () -> Void
    @State private var model: PaywallModel?

    var body: some View {
        if let model {
            PaywallPage(model: model)
        } else {
            RColor.backgroundCanvas
                .ignoresSafeArea()
                .task {
                    model = PaywallModel(paywall: FixedPricePaywall(), tease: Self.tease, onDone: { _ in onDone() })
                }
        }
    }

    /// The first episode's title and length are not on this host yet (FR.b5.tease), so the plain words.
    static let tease = PaywallModel.Tease(title: "your first episode", subline: "your first episode", progress: 10.0 / 100.0)
}
