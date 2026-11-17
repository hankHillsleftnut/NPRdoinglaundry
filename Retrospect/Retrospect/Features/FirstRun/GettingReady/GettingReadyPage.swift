//
//  GettingReadyPage.swift
//  ON-10 getting ready, as change 48's dreaming E1 (F233 F236 F238 F243, picked from
//  videos/options/onboarding/48-dreaming/E1-prompt-in-field.mp4; ported from proto/onboarding-v2-14nov
//  15b514a3 ProtoOnbDreamE2.swift, layout 1): no header; the blue dot with the quill writing in it; Retro
//  thinking aloud as the hero, one line at a time, the old line out and then the new one in (F236); and at
//  the foot the question as the field's own two-line prompt in a tall soft field, with the mic. The lines
//  are live from the first read of the person's calendar and mail (F260, `Flows.Dreaming`); the page never
//  makes one up, so before the first line (a slow read: founder's pick A) there is only the dot and the field.
//  There is no "nothing connected" branch: connecting is required before this page (F263). The flow's progress row stays
//  at the top (the bar is the flow's, not this page's). Answers still go in by voice or typing, the episode
//  watch still hands off once, and "go to my journal" still shows after 15 minutes or a quiet week. Data and
//  decisions come only through `GettingReadyModel`.
//
import SwiftUI

/// Builds the page and its model on the seams; `onReady` is called once, when the episode is made.
struct GettingReadyPageContainer: View {
    let firstRun: any Flows.FirstRun
    let episode: any Flows.FirstEpisode
    /// Change 48: the thinking-aloud lines; none by default (previews and the sample flow).
    var dreaming: any Flows.Dreaming = NoDreaming()
    /// Nil until the live ear exists: the page is then a typed page.
    var listening: (any Flows.Listening)?
    /// The `this.week` answer kept from an earlier launch (the sample flow's resume).
    var kept: String?
    var onAnswered: (Flows.QuestionKey, String) -> Void = { _, _ in }
    var onReady: () -> Void = {}
    /// "go to my journal" (after 15 minutes of waiting, or a quiet week).
    var onLeave: () -> Void = {}
    /// The page stays mounted under the tease but must not listen: true turns the ear off, false back on.
    var listeningPaused = false

    @State private var model: GettingReadyModel?

    var body: some View {
        if let model {
            GettingReadyPage(model: model)
                .onChange(of: listeningPaused) { _, paused in model.setListeningPaused(paused) }
        } else {
            // the model is made once, with the page (SwiftUI may build this view more than once)
            RColor.backgroundCanvas
                .ignoresSafeArea()
                .onAppear { model = makeModel() }
        }
    }

    private func makeModel() -> GettingReadyModel {
        let model = GettingReadyModel(firstRun: firstRun, episode: episode, dreaming: dreaming, listening: listening, kept: kept)
        model.onAnswered = onAnswered
        model.onReady = onReady
        model.onLeave = onLeave
        return model
    }
}

struct GettingReadyPage: View {
    @Bindable var model: GettingReadyModel
    var progress: FlowProgress = GettingReadyModel.progress

    @Environment(\.rCompactHeight) private var compactHeight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where the progress line is drawn: `from` on the first frame, `to` once the page is up.
    @State private var shownProgress: Double?
    @FocusState private var typing: Bool

    /// 20 on the smallest phones (craft 8.4), 24 elsewhere.
    private var margin: CGFloat {
        compactHeight ? RDimension.space5 : RDimension.spaceScreenMargin
    }

    /// Things arriving and leaving on the page: the standard curve, a short fade with Reduce Motion.
    private var motion: Animation {
        reduceMotion ? RMotion.standard(RNumber.motionDurationFast) : RMotion.standard(RNumber.motionDurationSlow)
    }

    /// F236: the old line leaves first, then the new one arrives; they never overlap (the prototype's hand-over).
    /// F353 (founder: "make sure all animations are like this", 120 fps): no blur is animated. The new line fades in
    /// as it rises a few points into place; the old one fades out.
    private var handOver: AnyTransition {
        if reduceMotion {
            return AnyTransition.opacity.animation(RMotion.standard(RNumber.motionDurationFast))
        }
        return .asymmetric(
            insertion: AnyTransition.opacity.combined(with: .offset(y: RDimension.space2))
                .animation(RMotion.standard(RNumber.motionDurationSlow).delay(RNumber.motionDurationBase)),
            removal: AnyTransition.opacity.animation(RMotion.exit(RNumber.motionDurationFast))
        )
    }

    var body: some View {
        if let model {
            GettingReadyPage(model: model)
                .onChange(of: listeningPaused) { _, paused in model.setListeningPaused(paused) }
        } else {
            // the model is made once, with the page (SwiftUI may build this view more than once)
            RColor.backgroundCanvas
                .ignoresSafeArea()
                .onAppear { model = makeModel() }
        }
    }

    private func makeModel() -> GettingReadyModel {
        let model = GettingReadyModel(firstRun: firstRun, episode: episode, dreaming: dreaming, listening: listening, kept: kept)
        model.onAnswered = onAnswered
        model.onReady = onReady
        model.onLeave = onLeave
        return model
    }
}

struct GettingReadyPage: View {
    @Bindable var model: GettingReadyModel
    var progress: FlowProgress = GettingReadyModel.progress

    @Environment(\.rCompactHeight) private var compactHeight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where the progress line is drawn: `from` on the first frame, `to` once the page is up.
    @State private var shownProgress: Double?
    @FocusState private var typing: Bool

    /// 20 on the smallest phones (craft 8.4), 24 elsewhere.
    private var margin: CGFloat {
        compactHeight ? RDimension.space5 : RDimension.spaceScreenMargin
    }

    /// Things arriving and leaving on the page: the standard curve, a short fade with Reduce Motion.
    private var motion: Animation {
        reduceMotion ? RMotion.standard(RNumber.motionDurationFast) : RMotion.standard(RNumber.motionDurationSlow)
    }

    /// F236: the old line leaves first, then the new one arrives; they never overlap (the prototype's hand-over).
    private var handOver: AnyTransition {
        if reduceMotion {
            return .rBlurReplace(reduceMotion: true)
        }
        return .asymmetric(
            insertion: AnyTransition(.blurReplace).animation(RMotion.standard(RNumber.motionDurationSlow).delay(RNumber.motionDurationBase)),
            removal: AnyTransition.opacity.animation(RMotion.exit(RNumber.motionDurationFast))
        )
    }

    var body: some View {
        VStack(spacing: RDimension.space0) {
            // the flow's one top row. No back chevron (founder decision 10: no back while the episode is made);
            // its space is kept, so the bar and the question sit where every onboarding page puts them
            RFlowTopRow(
                fraction: GettingReadyModel.flowFraction(
                    phase: model.phase, shown: shownProgress ?? (reduceMotion ? progress.to : progress.from)
                ),
                id: "gettingReady",
                margin: margin
            )
            // O.dreaming (change 48): the E1 dreaming column replaces the scrolling column and composer
            dreamingColumn
        }
        .background(RColor.backgroundCanvas.ignoresSafeArea())
        // an answer that wasn't kept: the error haptic, and VoiceOver hears where the words went
        .rErrorHaptic(isFailing: model.isFailing)
        .rErrorAnnouncement(model.isFailing ? QuestionsModel.offlineLine : nil, attempt: model.failures)
        .task { await model.run() }
        .task { await model.dream() }
        .onAppear {
            shownProgress = progress.to
            AccessibilityNotification.Announcement(GettingReadyModel.arrival).post()
        }
        .onDisappear { model.pageLeft() }
        .onChange(of: model.draft) { _, draft in
            // the return key sends (the field grows to two lines, so a newline is never part of an answer)
            if draft.contains("\n") {
                let text = draft.replacingOccurrences(of: "\n", with: " ")
                Task { await model.sendTyped(text) }
                return
            }
            model.draftChanged()
        }
        .onChange(of: model.phase) { _, _ in
            if let announcement = model.announcement {
                AccessibilityNotification.Announcement(announcement).post()
            }
        }
        .accessibilityIdentifier("screen.ON-10")
    }

    // MARK: - E1

    /// The prototype's column: room above, the dot, the line under it in a fixed box (so a new line never moves
    /// the dot), room, then the field.
    private var dreamingColumn: some View {
        VStack(spacing: RDimension.space0) {
            Spacer(minLength: RDimension.space16)
            DreamingDot()
                .accessibilityIdentifier("gettingReady.dot")
            ZStack {
                if let thought = model.thought {
                    // a hyphenated word never breaks at its hyphen ("one-on-ones"): non-breaking hyphens
                    Text(thought.text.replacingOccurrences(of: "-", with: "\u{2011}"))
                        .rText(.inviteTitle)
                        .foregroundStyle(RColor.textPrimary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .id(thought.id)
                        .transition(handOver)
                        .accessibilityIdentifier("gettingReady.thought")
                }
            }
            .frame(height: RDimension.space16 * 2, alignment: .top) // literal-ok: the prototype's line box, two dot-heights
            .padding(.top, RDimension.space8)
            .padding(.horizontal, RDimension.space4)
            .accessibilityElement(children: .combine)
            Spacer(minLength: RDimension.space8)
            if model.canLeave {
                RPill(title: GettingReadyModel.journalPill, style: .neutral, size: .medium, action: { model.leaveTapped() })
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, RDimension.space4)
                    .transition(.rBlurReplace(reduceMotion: reduceMotion))
                    .accessibilityIdentifier("gettingReady.journal")
            }
            promptInField
                .padding(.bottom, RDimension.space8)
        }
        .padding(.horizontal, margin)
        .animation(motion, value: model.canLeave)
    }

    /// What the field shows when nothing is being typed: the words heard (or the last kept answer), else the question.
    private var heard: String {
        model.spokenWords
    }

    /// E1 (F243): the question is the field's own prompt, two quiet lines inside a tall soft field, with the mic.
    /// Listening, the words heard replace the prompt; tap the field to type instead, return to send.
    private var promptInField: some View {
        HStack(alignment: .top, spacing: RDimension.space3) {
            ZStack(alignment: .topLeading) {
                if model.draft.isEmpty {
                    Text(heard.isEmpty ? GettingReadyModel.question : heard)
                        .rText(heard.isEmpty ? .body : .composerText)
                        .foregroundStyle(heard.isEmpty ? RColor.textPlaceholder : RColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentTransition(.opacity)
                        .accessibilityHidden(model.composerMode == .muted)
                }
                if model.composerMode == .muted {
                    TextField("", text: $model.draft, axis: .vertical)
                        .rText(.composerText)
                        .foregroundStyle(RColor.textPrimary)
                        .lineLimit(1 ... 4)
                        .submitLabel(.send)
                        .focused($typing)
                        .accessibilityLabel("your answer")
                        .accessibilityHint(GettingReadyModel.question)
                        .accessibilityIdentifier("gettingReady.field")
                }
            }
            .animation(motion, value: heard)
            if model.hasEar {
                Button {
                    let next: RVoiceComposer.Mode = model.composerMode == .listening ? .muted : .listening
                    model.setComposerMode(next)
                    typing = next == .muted
                } label: {
                    RSymbol(name: "mic", size: .small, tint: model.composerMode == .listening ? RColor.borderFocus : RColor.iconMuted)
                        .padding(.top, RDimension.space1)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.composerMode == .listening ? "type instead" : "talk")
                .accessibilityIdentifier("gettingReady.mic")
            }
        }
        .padding(RDimension.space5)
        .rRaised(RDimension.radiusComposer)
        .contentShape(RShape.rect(RDimension.radiusComposer))
        .onTapGesture {
            if model.composerMode == .listening {
                model.setComposerMode(.muted)
            }
            typing = true
        }
        .accessibilityIdentifier("gettingReady.composer")
    }
}

#if DEBUG
#Preview("getting ready · live") { GettingReadyLaunch(scenario: .gettingReady) }
#Preview("getting ready · Paper's frame") { GettingReadyLaunch(scenario: .gettingReadyStill) }
#endif
