//
//  RGuessOne.swift
//  O1 (7 Dec, canvas test "one way per job": "the same guess card, the same yes/not quite"): one guess card for
//  the journal, the goals tab and a goal's page, in place of today's three (the dashed RGuessCard, the grey
//  GoalGuessCard, the grey compact one). A was graded 8 (N28) and is the default; Debug can still draw today or
//  B to compare: `-DemoGuess today|B`.
//
//  One anatomy in both options (batch 3 GO's compact card): the question (Hedvig 17 / 22), 12, then
//  [yes] [not quite] with "a guess" at the row's end; padding 16 / 20, radius.card.
//  O1 A, the dashed guess: the journal's inference surface and dashed edge. Yes closes the dash into a raised
//  card that says "kept". Not quite steps it back, then folds it shut.
//  O1 B, keep or throw: the same card on raised paper, "a guess" marked by a small dashed ring. Yes snaps it
//  (one settle bounce), "kept". Not quite lifts it and throws it down and away; it can also be held and thrown.
//
//  The card never takes itself off the page: when it is time to go it calls `leave` inside the right animation,
//  and the host drops it from its column with `RGuessOne.leaving(...)` as the transition, so the rows below close
//  up on the same spring and nothing is left behind.
//
import SwiftUI

struct RGuessOne: View {
    /// A (dashed) or B (paper). Today's look draws the dashed card.
    let look: RGuessLook
    /// Always a yes / no question.
    let question: String
    /// What the card says once kept: "kept · from 2 things", "kept · added to your goals".
    let kept: String
    let phase: RGuessCard.Phase
    /// Sends the answer, one verdict at a time; true when it landed (or is kept on the phone to send later).
    let answer: (RGuessCard.Verdict) async -> Bool
    /// Called when the card should leave the page after "not quite", inside the animation the rows below close
    /// up on. The host drops the card from its column, with `RGuessOne.leaving` as the transition.
    let leave: () -> Void
    /// Opens "why": what the guess rests on. Nil while there is nowhere to open it; "a guess" is then plain words.
    var openWhy: (() -> Void)?
    /// What the guess rests on, for VoiceOver before an answer ("from 2 things, stress and sleep"), while the
    /// card itself keeps it behind "a guess". Nil when the host has nothing to say.
    var about: String?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// f240: in the shell, a touch the drawer, the pages or a scroll took is never an answer.
    @Environment(\.shellSwipe) private var arbiter
    @State private var once = RAnswerOnce()
    /// "kept" is showing (the answers have gone, the card has its kept height and surface).
    @State private var keptShown: Bool
    /// A: the dash has closed into a whole line.
    @State private var dashClosed: Bool
    /// A, not quite: stepped back to opacity.declined, before it folds.
    @State private var steppedBack = false
    /// B: lifted, before a throw or under a held finger.
    @State private var lifted = false
    /// B, yes: the whole card pressed, before it snaps back.
    @State private var pressed = false
    /// B, held: where the finger has carried it.
    @State private var carried: CGSize = .zero
    /// On its way off the page: nothing on it answers any more.
    @State private var leaving = false

    init(
        look: RGuessLook,
        question: String,
        kept: String,
        phase: RGuessCard.Phase,
        answer: @escaping (RGuessCard.Verdict) async -> Bool,
        leave: @escaping () -> Void,
        openWhy: (() -> Void)? = nil,
        about: String? = nil
    ) {
        self.look = look
        self.question = question
        self.kept = kept
        self.phase = phase
        self.answer = answer
        self.leave = leave
        self.openWhy = openWhy
        self.about = about
        // a guess already answered arrives answered: nothing replays
        let isKept = Self.isKept(phase)
        _keptShown = State(initialValue: isKept)
        _dashClosed = State(initialValue: isKept)
    }

    static func isKept(_ phase: RGuessCard.Phase) -> Bool {
        phase == .confirmed || phase == .savedOnPhone(.yes)
    }

    static func isDeclined(_ phase: RGuessCard.Phase) -> Bool {
        phase == .declined || phase == .savedOnPhone(.no)
    }

    /// The answers can be used: offered, or a failed answer to send again.
    static func canAnswer(_ phase: RGuessCard.Phase) -> Bool {
        phase == .offered || phase == .failed
    }

    private var isPaper: Bool {
        look == .paper
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RGuessRule.gap) {
            Text(question)
                .rText(.guessAsk)
                .foregroundStyle(RColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            foot
            if let note {
                Text(note.text).rText(.metaLine).foregroundStyle(note.color).rBlurReplace()
            }
        }
        .padding(.vertical, RGuessRule.padV)
        .padding(.horizontal, RGuessRule.padH)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { surface }
        // one layer, so the surface and the words step back together
        .compositingGroup()
        .opacity(steppedBack ? RNumber.opacityDeclined : 1)
        .scaleEffect(scale)
        .rotationEffect(.degrees(isPaper ? RGuessRule.carriedLean(carried) : 0))
        .offset(carried)
        .allowsHitTesting(!leaving)
        // B only, and only while it can be answered; otherwise the pills and the page keep every touch
        .gesture(holdAndThrow, including: isPaper && Self.canAnswer(phase) && !leaving ? .all : .subviews)
        .sensoryFeedback(trigger: phase) { _, new in
            switch new {
            case .confirmed, .savedOnPhone: RHaptic.confirm
            case .declined: RHaptic.select
            case .failed: RHaptic.error
            case .offered, .pending: nil
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityActions {
            // the same path as a tap: one verdict at a time (and the only way to "throw" without a drag)
            if Self.canAnswer(phase), !leaving {
                Button("yes") { choose(.yes) }
                Button("not quite") { choose(.no) }
            }
            if let openWhy {
                Button("why", action: openWhy)
            }
        }
        .onChange(of: phase) { old, new in
            landed(from: old, to: new)
            // once per change, never on appearing
            if let announcement = RGuessCard.announcement(for: new) {
                AccessibilityNotification.Announcement(announcement).post()
            }
        }
    }

    /// B's lift and press are one scale: 1.01 lifted, 0.98 pressed, 1 at rest.
    private var scale: CGFloat {
        if lifted {
            return RGuessRule.lift
        }
        return pressed ? RGuessRule.snapPress : 1
    }

    // MARK: - Parts

    /// The answers, or "kept" in their place. The answers keep their room while a declined card steps back, so
    /// it folds from its full height.
    @ViewBuilder private var foot: some View {
        if keptShown {
            HStack(spacing: RGuessRule.pair) {
                RSymbol(name: "checkmark", size: .check, tint: RColor.inferenceMarker)
                Text(kept).rText(.metaLine).foregroundStyle(RColor.textLabel)
            }
            // in over fast, after the answers have gone and a short pause (T1's swap); Reduce Motion: the same fade
            .transition(.opacity.animation(RMotion.standard(RNumber.motionDurationFast).delay(RNumber.motionDurationFast + RGuessRule.swapPause)))
        } else {
            answers
                // A, not quite: the answers go as the card steps back; B's are thrown with it
                .opacity(steppedBack ? 0 : 1)
                .transition(.opacity.animation(RMotion.standard(RNumber.motionDurationFast)))
        }
    }

    private var answers: some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: RGuessRule.pair))
            : AnyLayout(HStackLayout(spacing: RGuessRule.pair))
        return layout {
            RPill(title: "yes", style: .raised, size: .medium, pending: phase == .pending(.yes)) { tapped(.yes) }
                .disabled(isPending)
            RPill(title: "not quite", style: .raised, size: .medium, pending: phase == .pending(.no)) { tapped(.no) }
                .disabled(isPending)
            if !stacked {
                Spacer(minLength: RGuessRule.pair)
            }
            mark
        }
        // the pills' 44 hit area reaches past the row, so the row is as tall as the pills look (36)
        .padding(.vertical, -(RDimension.sizeTouchTarget - RDimension.sizeControlMedium) / 2)
    }

    /// "a guess" at the end of the answers: A's dot, B's dashed ring. With somewhere to open it, it opens why.
    @ViewBuilder private var mark: some View {
        let words = HStack(spacing: RGuessRule.pair) {
            if isPaper {
                ring
            } else {
                Circle()
                    .fill(RColor.inferenceMarker)
                    .frame(width: RDimension.sizeStepDot, height: RDimension.sizeStepDot)
            }
            Text("a guess").rText(.metaLine).foregroundStyle(RColor.textLabel)
        }
        if let openWhy {
            Button(action: openWhy) {
                words
                    // the words keep their size; the hit area reaches 44
                    .frame(minHeight: RDimension.sizeTouchTarget)
                    .contentShape(Rectangle())
            }
            .rPress(kind: .dim)
        } else {
            words
        }
    }

    /// B: the guess icon's own ring, small: a dashed circle round a dot.
    private var ring: some View {
        Circle()
            .strokeBorder(RColor.inferenceMarker, style: StrokeStyle(lineWidth: RGuessRule.ringLine, dash: RGuessRule.ringDash))
            .overlay {
                Circle().fill(RColor.inferenceMarker).frame(width: RGuessRule.ringDot, height: RGuessRule.ringDot)
            }
            .frame(width: RGuessRule.ring, height: RGuessRule.ring)
    }

    /// A: the inference surface with its dashed edge, cross-fading to the raised card once kept (both stay in
    /// place, so keeping never re-creates the card). B: raised paper from the start.
    @ViewBuilder private var surface: some View {
        if isPaper {
            Color.clear.rRaised(RDimension.radiusCard)
        } else {
            ZStack {
                Color.clear
                    .rRaised(RDimension.radiusCard)
                    .opacity(keptShown ? 1 : 0)
                RShape.rect(RDimension.radiusCard)
                    .fill(RColor.inferenceSurface)
                    .overlay {
                        RGuessDashEdge(
                            line: contrast == .increased ? RDimension.sizeInferenceEdgeIncreased : RDimension.sizeBorderDefault,
                            close: dashClosed ? 1 : 0
                        )
                        .fill(RColor.inferenceBorder)
                    }
                    .opacity(keptShown ? 0 : 1)
            }
        }
    }

    /// The line under the answers after an answer that didn't land as usual.
    private var note: (text: String, color: Color)? {
        switch phase {
        case .failed: ("couldn't save that · try again", RColor.statusDangerText)
        case .savedOnPhone: ("saved on this phone", RColor.textLabel)
        default: nil
        }
    }

    private var isPending: Bool {
        if case .pending = phase {
            return true
        }
        return false
    }

    // MARK: - Answering

    /// A finger's tap on a pill: the lift of a drag (the drawer, the pages, a scroll) answers nothing (f240).
    private func tapped(_ verdict: RGuessCard.Verdict) {
        guard RGuessCard.answersTap(arbiter: arbiter) else { return }
        choose(verdict)
    }

    private func choose(_ verdict: RGuessCard.Verdict) {
        // one verdict per answer: a second tap while the first is on its way does nothing
        guard !isPending, !leaving else { return }
        Task {
            await once.send {
                let saved = await answer(verdict)
                if !saved {
                    // it didn't save: a card carried off by the finger comes back to its place
                    comeBack()
                }
            }
        }
    }

    /// The answer landed (the host's phase changed): keep it, or send it off the page.
    private func landed(from old: RGuessCard.Phase, to new: RGuessCard.Phase) {
        if Self.isKept(new), !Self.isKept(old) {
            keep()
        } else if Self.isDeclined(new), !Self.isDeclined(old) {
            goAway()
        } else if Self.canAnswer(new) {
            if Self.takesBackKept(showing: keptShown, phase: new) {
                // a "yes" that was taken back (it didn't save, or was refused later): the answers come back
                withAnimation(RMotion.gated(RMotion.sheet, reduceMotion: reduceMotion)) {
                    keptShown = false
                    dashClosed = false
                }
            }
            comeBack()
        }
    }

    /// The card shows "kept" but its guess can be answered again: the kept look goes, the answers come back.
    static func takesBackKept(showing kept: Bool, phase: RGuessCard.Phase) -> Bool {
        kept && canAnswer(phase)
    }

    /// Yes. The answers swap for "kept" and the card takes its kept height on sheet. A: the dash closes over 280 ms
    /// and the raised surface comes up under it. B: the card takes the press, then snaps back on settle.
    private func keep() {
        withAnimation(RMotion.gated(RMotion.sheet, reduceMotion: reduceMotion)) {
            keptShown = true
            lifted = false
            carried = .zero
        }
        withAnimation(RMotion.standard(reduceMotion ? RNumber.motionDurationFast : RGuessRule.dashClose)) {
            dashClosed = true
        }
        guard isPaper, !reduceMotion else { return }
        withAnimation(RMotion.standard(RNumber.motionDurationPressIn)) {
            pressed = true
        } completion: {
            withAnimation(RMotion.settle) { pressed = false }
        }
    }

    /// Not quite. A: step back over 140 ms, then fold shut on sheetDismiss (the host's rows close on it too).
    /// B: lift over 140 ms, then the throw; a card already carried by the finger is thrown from where it is.
    /// Reduce Motion: one 140 ms cross-fade where it is, nothing travels.
    private func goAway() {
        guard !leaving else { return }
        leaving = true
        if reduceMotion {
            withAnimation(RMotion.standard(RNumber.motionDurationFast)) { leave() }
            return
        }
        if isPaper {
            if lifted {
                withAnimation(RMotion.sheet) { leave() }
            } else {
                withAnimation(RMotion.standard(RNumber.motionDurationFast)) {
                    lifted = true
                } completion: {
                    // unless the answer was taken back meanwhile (it didn't save)
                    guard leaving else { return }
                    withAnimation(RMotion.sheet) { leave() }
                }
            }
        } else {
            withAnimation(RMotion.standard(RNumber.motionDurationFast)) {
                steppedBack = true
            } completion: {
                guard leaving else { return }
                withAnimation(RMotion.sheetDismiss) { leave() }
            }
        }
    }

    /// Back to rest: a held card let go short, or an answer that didn't save. On popover, a small settle.
    private func comeBack() {
        guard lifted || carried != .zero || steppedBack || leaving else { return }
        withAnimation(RMotion.gated(RMotion.popover, reduceMotion: reduceMotion)) {
            lifted = false
            carried = .zero
            steppedBack = false
            leaving = false
        }
    }

    // MARK: - B: held and thrown

    /// Hold 250 ms and the card lifts; it then follows the finger 1:1. Let go past the commit and it is thrown
    /// (the same "not quite" as the pill); short of it, it springs back.
    private var holdAndThrow: some Gesture {
        LongPressGesture(minimumDuration: RGuessRule.hold)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .onChanged { value in
                guard case let .second(true, drag) = value else { return }
                if !lifted {
                    withAnimation(RMotion.gated(RMotion.snappy, reduceMotion: reduceMotion)) { lifted = true }
                }
                if let drag {
                    carried = drag.translation
                }
            }
            .onEnded { value in
                guard case let .second(true, drag?) = value,
                      RGuessRule.commits(translation: drag.translation, velocity: drag.velocity) else {
                    comeBack()
                    return
                }
                carried = drag.translation
                choose(.no)
            }
    }

    // MARK: - Leaving the page

    /// The transition the host gives the card (or the row it sits in), so it leaves as its option says while the
    /// rows below close up. A: the height closes from the foot while the words blur and fade. B: thrown down and
    /// away on the flight spring, folding on the shrink spring, fading over the end of the fall. Reduce Motion (and
    /// today's look): a 140 ms cross-fade.
    static func leaving(look: RGuessLook, reduceMotion: Bool) -> AnyTransition {
        let fade = AnyTransition.opacity.animation(RMotion.standard(RNumber.motionDurationFast))
        if reduceMotion {
            return fade
        }
        switch look {
        case .today:
            return fade
        case .dashed:
            return .asymmetric(
                insertion: fade,
                removal: .modifier(active: RGuessFold(progress: 1), identity: RGuessFold(progress: 0))
            )
        case .paper:
            let flight = AnyTransition
                .modifier(active: RGuessFlight(progress: 1), identity: RGuessFlight(progress: 0))
                .animation(RMotion.throwFlight)
            let shrink = AnyTransition
                .modifier(active: RGuessShrink(progress: 1), identity: RGuessShrink(progress: 0))
                .animation(RMotion.throwShrink)
            return .asymmetric(insertion: fade, removal: shrink.combined(with: flight))
        }
    }

    // MARK: - VoiceOver

    /// What VoiceOver reads for the whole card.
    var accessibilityText: String {
        // the question ends once, whether or not it came with its own stop
        let sentence = question.last.map { ".?!".contains($0) } == true ? question : question + "."
        if Self.isKept(phase) {
            return "\(kept.replacingOccurrences(of: " · ", with: ", ")): \(sentence)"
        }
        var text = "a guess: \(sentence)"
        if let about, !about.isEmpty {
            text += " \(about)."
        }
        if phase == .failed {
            text += " couldn't save that, try again."
        }
        return text
    }
}

extension View {
    /// O1 A / B: a row that holds the one guess card leaves the way the card does (folds shut, or is thrown over
    /// the rows below). Any other row is untouched.
    @ViewBuilder
    func rGuessLeaves(_ holdsGuess: Bool, reduceMotion: Bool) -> some View {
        if holdsGuess {
            transition(RGuessOne.leaving(look: .current, reduceMotion: reduceMotion)).zIndex(1)
        } else {
            self
        }
    }
}

/// O1 A: the guess's dashed edge with a gap that can close. At 0 it is the DS's dash (dash and gap equal, a whole
/// number of pairs round the card, so it closes without a stub); toward 1 each dash grows into its gap; at 1 it is
/// one whole line. Drawn inside the shape, as `strokeBorder` draws it.
struct RGuessDashEdge: Shape {
    var cornerRadius: CGFloat = RDimension.radiusCard
    var line: CGFloat = RDimension.sizeBorderDefault
    var close: CGFloat

    var animatableData: CGFloat {
        get { close }
        set { close = newValue }
    }

    /// The dash and the gap for a closing share: together they always span one pair.
    static func pattern(unit: CGFloat, close: CGFloat) -> (dash: CGFloat, gap: CGFloat) {
        let gap = unit * (1 - min(max(close, 0), 1))
        return (2 * unit - gap, gap)
    }

    func path(in rect: CGRect) -> Path {
        let edge = RShape.rect(cornerRadius).inset(by: line / 2).path(in: rect)
        let unit = RInferenceEdge.dash(around: rect.size, cornerRadius: cornerRadius, line: line)
        let pattern = Self.pattern(unit: unit, close: close)
        guard pattern.gap > RGuessRule.dashShut else {
            return edge.strokedPath(StrokeStyle(lineWidth: line))
        }
        return edge.strokedPath(StrokeStyle(lineWidth: line, dash: [pattern.dash, pattern.gap]))
    }
}

/// O1 A, not quite: the card folds shut. Its height closes from the foot (a mask, so the layout is the host's to
/// close) while the words blur out and fade; gone with its last few points, so no dashed line is left behind.
struct RGuessFold: ViewModifier, Animatable {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let shut = min(max(progress, 0), 1)
        content
            .blur(radius: RGuessRule.foldBlur * shut)
            .opacity(1 - shut)
            // the mask overhangs the card by the raised shadow's reach, so a kept card (never folded) keeps its whole
            // shadow and its round corners: a mask the card's own size cut the shadow square at its foot (N24, O1 A)
            .mask(alignment: .top) {
                Rectangle()
                    .padding(-Self.shadowReach)
                    .scaleEffect(x: 1, y: 1 - shut, anchor: .top)
            }
    }

    /// How far `rRaised`'s ambient shadow reaches past the card: its 30 blur and 24 drop.
    static let shadowReach: CGFloat = 54 // literal-ok: RDepth rRaised ambient, radius 30 + y 24
}

/// O1 B, not quite: the thrown card's flight, down and a little across, leaning, fading over the end of the fall.
struct RGuessFlight: ViewModifier, Animatable {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    /// How much of the card still shows this far into the fall.
    static func shows(fall: CGFloat) -> Double {
        1 - Double(min(max((fall - RGuessRule.fadeFrom) / RGuessRule.fadeSpan, 0), 1))
    }

    func body(content: Content) -> some View {
        let fall = RGuessRule.fall * progress
        content
            .rotationEffect(.degrees(RGuessRule.lean * progress))
            .offset(x: RGuessRule.drift * progress, y: fall)
            .opacity(Self.shows(fall: fall))
    }
}

/// O1 B, not quite: the thrown card folding small on its own spring (it shrinks first, arrives second).
struct RGuessShrink: ViewModifier, Animatable {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.scaleEffect(1 - (1 - RGuessRule.fold) * min(max(progress, 0), 1))
    }
}
