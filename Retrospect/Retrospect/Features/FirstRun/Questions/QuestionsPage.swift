//
//  QuestionsPage.swift
//  P02.min, ON-3–9: the onboarding questions (Paper "05 · the app in order" `col · ON-3–9`,
//  frame ON-4a; offline from 05b ON-4a "offline (answer kept)"). One top row (`RFlowTopRow`, change 37):
//  a quiet back chevron on the left and the progress hairline filling the rest of the same line (3pt
//  surface.track, ink fill creeping forward each question, further for the early ones, never a count;
//  VoiceOver reads "step 3 of 5"); nothing on the right (no
//  skip, founder rule; Paper still draws one); Retro's question in the inky title face; your
//  words under it once sent, inky at 2xl in text.secondary; the offline line under them when a
//  send wasn't kept; the voice composer pinned at the bottom with no mic (typing only; the
//  keyboard's own dictation is how a person talks in 0.1). Each question blur-replaces the last
//  (a cross-fade with Reduce Motion; the M13 type-out is out of scope). Margins 24 (20 on SE).
//  Data comes only through `Flows.FirstRun`, sample or live; the host hears `onDone` once.
//  QU.followups.a: with an ear on the seam the composer listens (Paper 1F6E-0: bars, "listening…",
//  mic off) and your words land under the question as they are heard (#201's HeardWords); five quiet
//  seconds end the answer ("thinking…"); no Done button (F47). Mic off types; the mic listens again. Without an ear: as above.
//  WK.onboarding-voice: with a voice, Retro asks out loud ("retro is speaking…", a tap cuts in) and says a short
//  reflection before the next question; the mic refused says so with a Settings link (O6); leaving the app mid-answer
//  keeps the words and listens again on return.
//
import SwiftUI

extension RTextStyle {
    /// Your words under the question: the inky card face at --text-2xl, card tracking, leading
    /// snug (Paper `c:onboarding/your-words`).
    static let answerWords = RTextStyle(
        family: .inky(axis: -10),
        size: RDimension.fontSize2xl,
        weight: .regular,
        tracking: RNumber.fontTrackingCard,
        leading: RTextStyle.body.leading,
        relativeTo: .title2
    )
}

/// Builds the page and its model on a `Flows.FirstRun`; `onDone` is called once, when every
/// question is answered and the seam has been told.
struct QuestionsPageContainer: View {
    let data: any Flows.FirstRun
    /// Which stretch of the questions the page asks (the host: the first part, then the rest after connect).
    var part: QuestionsModel.Part = .whole
    /// The questions' part of the first run's progress bar; nil is the part's own.
    var flowRange: ClosedRange<Double>?
    /// Words kept from an earlier launch (the sample flow's resume); empty for a fresh page.
    var kept: [Flows.QuestionKey: String] = [:]
    /// Each answer the seam kept, for a host that keeps the words.
    var onAnswered: (Flows.QuestionKey, String) -> Void = { _, _ in }
    /// O.chat: the questions as one running chat. Off (`Flows.chatInFirstRun`): one question at a time, as before.
    var chats = Flows.chatInFirstRun
    /// Opened by the next page's back (the sample flow, FLOW.edges): on the last question, words kept.
    var cameBack = false
    /// The seam's `finishQuestions()` already ran (the sample flow's earlier pass).
    var seamFinished = false
    /// Answers the door refused, with their words: the page opens on the first, ready to send again.
    var refused: [Flows.QuestionKey: String] = [:]
    /// The way back off the page's first question (the rest: back to connect); nil hides the chevron there.
    var onBack: (() -> Void)?
    var onDone: () -> Void = {}

    var body: some View {
        QuestionsPage(model: model())
            .id(ObjectIdentifier(data))
    }

    private func model() -> QuestionsModel {
        let model = QuestionsModel(
            data: data, part: part, flowRange: flowRange, kept: kept, cameBack: cameBack, seamFinished: seamFinished, refused: refused
        )
        model.onAnswered = onAnswered
        model.onBack = onBack
        model.onDone = onDone
        if chats {
            model.startChat()
        }
        return model
    }
}

struct QuestionsPage: View {
    @State private var model: QuestionsModel
    @Environment(\.rCompactHeight) private var compactHeight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    init(model: QuestionsModel) {
        _model = State(initialValue: model)
    }

    private var margin: CGFloat {
        compactHeight ? RDimension.spaceListInset : RDimension.spaceScreenMargin
    }

    /// The page's moves: the spring, or a short cross-fade with Reduce Motion.
    private var motion: Animation {
        reduceMotion ? RMotion.standard(RNumber.motionDurationFast) : RMotion.snappy
    }

    var body: some View {
        VStack(spacing: RDimension.space0) {
            topRow
            Group {
                if model.chat == nil {
                    ScrollView {
                        question
                            .padding(.horizontal, margin)
                            .padding(.top, compactHeight ? RDimension.space6 : RDimension.space8)
                            .padding(.bottom, RDimension.space6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    QuestionsChatThread(model: model, margin: margin) { chatNotices }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            // F244: soft edges top and bottom where the question meets the bar and the composer
            .rInsetEdges(surface: RColor.backgroundCanvas)
            .safeAreaInset(edge: .bottom) {
                composer
            }
        }
        // behind the keyboard too: its rounded top corners would show the window's white (F48)
        .background(RColor.backgroundCanvas.ignoresSafeArea(.all, edges: .all))
        // a send that wasn't kept: the error haptic and the offline line read out, once each
        .rErrorHaptic(isFailing: model.offline)
        .modifier(ListeningHaptics(composer: model.composer))
        // the next question is the next page: a tick as it arrives (F51)
        .sensoryFeedback(trigger: model.question?.key) { old, new in
            old != nil && new != nil ? RHaptic.select : nil
        }
        .rErrorAnnouncement(model.offline ? model.failureLine : nil, attempt: model.failures)
        // a new question replaced the last: VoiceOver hears it (not on open; the screen reads itself)
        .onChange(of: model.question?.key) {
            if let announcement = model.announcement {
                AccessibilityNotification.Announcement(announcement).post()
            }
        }
        .task {
            // VoiceOver reads each new question aloud: those users start with the mic, never an open ear
            model.autoListens = !voiceOver
            model.voiceOver = voiceOver
            model.announce = { AccessibilityNotification.Announcement($0).post() }
            await model.appear()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.sceneReturned()
            } else {
                model.sceneLeft(inactive: phase == .inactive)
            }
        }
        .onDisappear { model.disappear() }
        .accessibilityIdentifier("screen.ON-3")
    }

    // MARK: - The top row

    /// The quiet back chevron and the one global progress bar on one line (3pt, ink creeping forward over the
    /// track, further for the early answers); nothing on the right. On the first question the chevron is
    /// hidden and keeps its space.
    private var topRow: some View {
        RFlowTopRow(
            fraction: model.progress,
            id: "questions",
            margin: margin,
            barLabel: model.stepLabel,
            back: model.canGoBack ? { withAnimation(motion) { model.back() } } : nil
        )
    }

    // MARK: - The question

    /// One continuous scroll up (Question Rise, the first use of Step Turn): the old question shrinks, blurs,
    /// fades and moves up while the new one comes up into its place, both together. The ZStack keeps both
    /// in the same place.
    private var question: some View {
        ZStack(alignment: .topLeading) {
            if let current = model.question {
                questionColumn(current)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .animation(reduceMotion ? RMotion.standard(RNumber.motionDurationFast) : RMotion.sheetDismiss, value: model.question?.key)
    }

    private func questionColumn(_ current: Flows.FirstRunQuestion) -> some View {
        VStack(alignment: .leading, spacing: RDimension.space6) {
            Text(current.text)
                .rText(.inkTitle)
                .foregroundStyle(RColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("questions.question")
            if !model.heard.isEmpty {
                HeardWords(words: model.heard, identifier: "questions.heard")
                    .rDissolveWhenLeaving()
            } else if let answer = model.answer {
                Text(answer)
                    .rText(.answerWords)
                    .foregroundStyle(RColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .rDissolveWhenLeaving()
                    .accessibilityIdentifier("questions.answer")
            }
            if !model.quickAnswers.isEmpty {
                quickAnswers
            }
            if model.micRefused {
                micRefused
            }
            if model.offline {
                Text(model.failureLine)
                    .rText(.textMd)
                    .foregroundStyle(RColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .rBlurReplace()
                    .accessibilityIdentifier("questions.offline")
            }
            // F338: a line of Retro's with no audio (the voice door failed) is shown here, in the offline line's
            // place and style, never spoken by the phone's own voice
            if let line = model.silentLine {
                Text(line)
                    .rText(.textMd)
                    .foregroundStyle(RColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .rBlurReplace()
                    .accessibilityIdentifier("questions.silentLine")
            }
        }
        .frame(maxWidth: RDimension.layoutReadingWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .id(current.key)
        .rQuestionRise()
        // the offline line comes and goes with its own blur; what's around it moves on the spring
        .animation(motion, value: model.offline)
        .animation(motion, value: model.silentLine)
    }

    /// What the chat shows under its newest line: the same chips, mic and failure lines as the single question.
    @ViewBuilder
    private var chatNotices: some View {
        if !model.quickAnswers.isEmpty {
            quickAnswers
        }
        if model.micRefused {
            micRefused
        }
        if model.canMoveOn {
            Button {
                Task { await model.moveOn() }
            } label: {
                Text("carry on")
                    .rText(.label)
                    .foregroundStyle(RColor.textPrimary)
                    .frame(minHeight: RDimension.sizeTouchTarget)
            }
            .rPress(small: true)
            .accessibilityIdentifier("questions.carryOn")
        }
        if let line = model.offline ? model.failureLine : model.lineOutsideChat {
            Text(line)
                .rText(.textMd)
                .foregroundStyle(RColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .rBlurReplace()
                .accessibilityIdentifier(model.offline ? "questions.offline" : "questions.silentLine")
        }
    }

    /// O6: the mic or speech was refused. One line and the way to turn it on; typing works meanwhile.
    private var micRefused: some View {
        VStack(alignment: .leading, spacing: RDimension.space2) {
            Text(VoiceRules.micOffLine)
                .rText(.textMd)
                .foregroundStyle(RColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                if let settings = URL(string: UIApplication.openSettingsURLString) {
                    openURL(settings)
                }
            } label: {
                Text("open settings")
                    .rText(.label)
                    .foregroundStyle(RColor.textPrimary)
                    .frame(minHeight: RDimension.sizeTouchTarget)
            }
            .rPress(small: true)
            .accessibilityIdentifier("questions.openSettings")
        }
        .rBlurReplace()
        .accessibilityIdentifier("questions.micOff")
    }

    /// Paper c:onboarding/quick-answers (MH9-0): chips wrapping 8 apart both ways.
    private let chipFlow = WordFlow(spacing: RDimension.space2, lineSpacing: RDimension.space2)

    private var quickAnswers: some View {
        chipFlow {
            ForEach(model.quickAnswers, id: \.self) { chip in
                RChoicePill(title: chip, isOn: model.isChosen(chip)) {
                    withAnimation(motion) {
                        model.toggle(chip)
                    }
                }
                .accessibilityIdentifier("questions.chip.\(chip)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // toggle refuses a tap while an answer is on its way: don't offer one (no stray haptic)
        .disabled(model.isSending || model.isFinished || model.isReplying)
    }

    // MARK: - The composer

    /// The composer's mode is the model's; the corner's taps go back to it (mic off types, the mic listens).
    private var composerMode: Binding<RVoiceComposer.Mode> {
        Binding(
            get: {
                if model.retroSpeaks {
                    return .speaking
                }
                return switch model.composer {
                case .listening: .listening
                case .thinking: .thinking
                case .typing: .muted
                }
            },
            set: { mode in
                withAnimation(motion) {
                    if mode == .muted {
                        model.typeInstead()
                    } else {
                        model.tapMic()
                    }
                }
            }
        )
    }

    private var composer: some View {
        RVoiceComposer(
            mode: composerMode,
            text: $model.draft,
            voice: model.canListen,
            placeholder: "type your answer…",
            fieldLabel: "your answer",
            onSend: { text in
                Task { await model.sendTyped(text) }
            },
            onInterrupt: { model.interruptSpeech() }
        )
        .voiceAnswer(level: { model.level })
        // the inset proposes the scroll view's height; the bar keeps its own
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, margin)
        .padding(.bottom, RDimension.space2)
        .accessibilityIdentifier("questions.composer")
    }
}

/// The ear opening and a quiet closing it, felt once each (VC.1).
private struct ListeningHaptics: ViewModifier {
    let composer: QuestionsModel.Composer

    func body(content: Content) -> some View {
        content
            .sensoryFeedback(RHaptic.listenStart, trigger: composer, condition: Self.opened)
            .sensoryFeedback(RHaptic.listenStop, trigger: composer, condition: Self.closed)
    }

    private static func opened(_ old: QuestionsModel.Composer, _ new: QuestionsModel.Composer) -> Bool {
        old != .listening && new == .listening
    }

    private static func closed(_ old: QuestionsModel.Composer, _ new: QuestionsModel.Composer) -> Bool {
        old == .listening && new == .thinking
    }
}
