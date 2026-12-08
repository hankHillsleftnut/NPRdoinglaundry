//
//  GettingReadyPage.swift
//  ON-10 getting ready, as change 48's dreaming E1 (F233 F236 F238 F243, picked from
//  videos/options/onboarding/48-dreaming/E1-prompt-in-field.mp4; ported from proto/onboarding-v2-14nov
//  15b514a3 ProtoOnbDreamE2.swift, layout 1): no header; the blue dot with the quill writing in it; Retro
//  thinking aloud, one line at a time, the old line out and then the new one in (F236). The page never
//  makes one up.
//  Dreaming callback (founder, 7 Dec; F021): the page opens on its promise ("i'm dreaming about you." and the call
//  back), with no sources or counts; under "what i'm thinking about" one thought at a time from the person's own
//  answers, cross-fading. The foot is "call me back" (ask once, then leave, at any time) and "or stay, and keep
//  talking", which alone opens the field and the mic. The flow's progress row stays at the top. Data and decisions
//  come only through `GettingReadyModel`.
//
import SwiftUI

/// Builds the page and its model on the seams; `onReady` is called once, when the episode is made.
struct GettingReadyPageContainer: View {
    let firstRun: any Flows.FirstRun
    let episode: any Flows.FirstEpisode
    /// Nil until the live ear exists: the page is then a typed page.
    var listening: (any Flows.Listening)?
    /// "call me back": none by default (previews and the sample flow), so nothing is asked of iOS.
    var callback: any Flows.StoryCallback = NoStoryCallback()
    /// The person's onboarding answers, for the thoughts.
    var answers: [Flows.QuestionKey: String] = [:]
    /// The `this.week` answer kept from an earlier launch (the sample flow's resume).
    var kept: String?
    var onAnswered: (Flows.QuestionKey, String) -> Void = { _, _ in }
    var onReady: () -> Void = {}
    /// "call me back" (or "go to my journal" on a quiet week): the person leaves the first run.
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
        let model = GettingReadyModel(
            firstRun: firstRun, episode: episode, listening: listening, callback: callback, answers: answers, kept: kept
        )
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

    /// F236: the old thought leaves first, then the new one arrives; they never overlap (the prototype's hand-over).
    /// F353 (120 fps): no blur is animated. A plain cross-fade: the old one fades out, the new one fades in after it.
    /// Reduce Motion: a short plain fade.
    private var handOver: AnyTransition {
        if reduceMotion {
            return AnyTransition.opacity.animation(RMotion.standard(RNumber.motionDurationFast))
        }
        return .asymmetric(
            insertion: AnyTransition.opacity
                .animation(RMotion.standard(RNumber.motionDurationSlow).delay(RNumber.motionDurationBase)),
            removal: AnyTransition.opacity.animation(RMotion.exit(RNumber.motionDurationBase))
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
            // O.dreaming (change 48): the E1 dreaming column replaces the scrolling column and composer. At the
            // largest text sizes, where it no longer fits, the same column scrolls
            ViewThatFits(in: .vertical) {
                dreamingColumn
                ScrollView { dreamingColumn }
                    .scrollBounceBehavior(.basedOnSize)
            }
        }
        .background(RColor.backgroundCanvas.ignoresSafeArea())
        // an answer that wasn't kept: the error haptic, and VoiceOver hears where the words went
        .rErrorHaptic(isFailing: model.isFailing)
        .rErrorAnnouncement(model.failureLine, attempt: model.failures)
        .task { await model.run() }
        .task { await model.think() }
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

    /// The column: room above, the dot, the promise (one title, one line), the quiet thought in a fixed box
    /// (so a new thought never moves anything), room, then the foot: the field once the person stays, "call me back",
    /// and the quiet way to stay.
    private var dreamingColumn: some View {
        VStack(spacing: RDimension.space0) {
            Spacer(minLength: RDimension.space8)
            DreamingDot()
                .accessibilityIdentifier("gettingReady.dot")
            promise
                .padding(.top, RSpace.group)
            thinking
                .padding(.top, RSpace.section)
            Spacer(minLength: RDimension.space8)
            if model.isStaying {
                promptInField
                    .padding(.bottom, RDimension.space4)
                    .transition(AnyTransition.opacity.animation(motion))
            }
            foot
                .padding(.bottom, RDimension.space6)
        }
        .padding(.horizontal, margin)
        .animation(motion, value: model.isStaying)
    }

    /// The first thing on screen: it takes a while, and Retro calls back. One VoiceOver element.
    private var promise: some View {
        VStack(spacing: RSpace.pair) {
            Text(GettingReadyModel.title)
                .rText(.inkTitle)
                .foregroundStyle(RColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(GettingReadyModel.body)
                .rText(.textMd)
                .foregroundStyle(RColor.textSecondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, RDimension.space4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("gettingReady.promise")
    }

    /// One thought at a time, quietly, under the promise. VoiceOver reads it as one element whose value is the
    /// thought: the value changes quietly, never an announcement each time.
    private var thinking: some View {
        // founder 7 Dec ("2 titles and 2 subtitles, and they're reversed"): no label over the thought, and the thought
        // is a quiet line under the promise, never a second title. Its fade is unchanged.
        VStack(spacing: RSpace.pair) {
            ZStack {
                if let thought = model.thought {
                    // a hyphenated word never breaks at its hyphen ("one-on-ones"): non-breaking hyphens
                    Text(thought.text.replacingOccurrences(of: "-", with: "\u{2011}"))
                        .rText(.textMd)
                        .foregroundStyle(RColor.textTertiary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .id(thought.id)
                        .transition(handOver)
                }
            }
            .frame(maxWidth: .infinity, minHeight: RDimension.space16, alignment: .top)
        }
        .padding(.horizontal, RDimension.space4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(GettingReadyModel.thinkingLabel)
        .accessibilityValue(model.thought?.text ?? "")
        .accessibilityIdentifier("gettingReady.thought")
    }

    /// "call me back" (it asks iOS the first time, then the person goes), and "or stay, and keep talking" until they do.
    private var foot: some View {
        VStack(spacing: RSpace.pair) {
            RButton(title: model.leaveTitle, status: model.isCallingBack ? .pending : .rest) {
                Task { await model.callMeBackTapped() }
            }
            .accessibilityIdentifier("gettingReady.callMeBack")
            if !model.isStaying {
                RButton(title: GettingReadyModel.stay, variant: .text) {
                    model.stayTapped()
                    typing = !model.hasEar
                }
                .accessibilityIdentifier("gettingReady.stay")
                .transition(AnyTransition.opacity.animation(motion))
            }
        }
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
