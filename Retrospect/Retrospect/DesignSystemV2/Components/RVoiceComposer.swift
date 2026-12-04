//
//  RVoiceComposer.swift
//  M14 C14: the voice composer, the bar at the bottom of Journal where you talk or type to Retro
//  (Paper approvals part 07 c:voice-composer/*, and the current board "everything · latest" JR-1;
//  the dark file's copies). A raised 56 pill, radius.composer, the state words 20 in from the
//  leading edge, and one 32 corner button that never moves: mute while voice is on, mic once
//  muted, the lit send once there are words. With `voice` off (a host with nothing to record
//  into) there is no mic: the corner is empty until there are words, then the lit send.
//
//  Listening (and thinking) take the current board's look: a 0.5 glow.primary.ring edge and
//  four offset glows outside the bar (founder c-tmcs3y). Typing grows like the composer
//  (RFieldGrowth, RGrowingField).
//
//  The journal asks for a page instead (`journalPage`, founder 5 Nov: "i don't want messaging a
//  bot"): it rests as "new journal", a tap on it opens the writing page (the keyboard comes up with it),
//  plain words on the canvas with the date above them, and the corner is a checkmark that completes the
//  journal. The page stays open, empty or not, until it is done or discarded; the host owns whether it
//  is open (`open`) and the discard (with its confirm when there are words).
//
//  F576: the journal's box listens its own way (`journalVoice`, RVoiceComposer+Heat.swift): no bars, no big glow.
//
import SwiftUI

extension RTextStyle {
    /// The voice composer's words and state line: SF 17, leading snug, card tracking (Paper part 07).
    static let composerText = RTextStyle(
        family: .text,
        size: RDimension.fontSizeBody,
        weight: .regular,
        tracking: RNumber.fontTrackingCard,
        leading: RTextStyle.body.leading,
        relativeTo: .body
    )
}

struct RVoiceComposer: View {
    /// How far the bar pads its words from its leading edge at rest (the long-note pill steps back out from it, F565).
    static let leadingInset = RDimension.space5

    enum Mode: Equatable {
        /// Your turn: it hears you; your words land on the page, not in the bar.
        case listening
        /// Retro's turn: dark bars; a tap anywhere cuts in.
        case speaking
        /// You've stopped; Retro is working out its reply.
        case thinking
        /// Voice off: a text field.
        case muted
    }

    @Binding var mode: Mode
    @Binding var text: String
    /// Offers the mic. Off for a host that can't record yet, so the bar never says
    /// "listening…" while keeping nothing (decision 4); on by default.
    var voice = true
    /// The live voice level, 0…1: yours while listening, Retro's while speaking. Nil rests the bars.
    var level: Double?
    /// The muted field's placeholder, and the name VoiceOver reads for it.
    var placeholder = "message retro…"
    /// F345: prompts the empty, unfocused bar types to itself in place of the placeholder; none by default.
    var prompts: [String] = []
    var fieldLabel = "message retro"

    var onSend: (String) -> Void = { _ in }
    /// Speaking: a tap anywhere on the bar.
    var onInterrupt: () -> Void = {}
    /// What VoiceOver calls the corner while Retro speaks. Nobody is listening then, so never
    /// "stop listening"; a host whose corner does something else names it (ON-5: "move on").
    var speakingCornerLabel = RVoiceComposer.typeInstead
    /// The surface: today's (the default) or Paper's box-shadows exactly (RVoiceComposerPaper.swift).
    var look = Look.current
    /// A live read of the voice level, polled every frame while listening (the ear's meter). Nil rests the bars.
    /// (Declared after `onSend`, so the init's trailing closure is still the send.)
    var levelSource: (() -> Double?)?
    /// Told when the bar's own field takes or loses focus (the journal's title follows it, F541): this field's
    /// focus, never the keyboard's, which another field or a sheet can raise.
    var onFocus: (Bool) -> Void = { _ in }
    func reportsFocus(_ report: @escaping (Bool) -> Void) -> Self {
        var composer = self
        composer.onFocus = report
        return composer
    }

    /// F345: the bar writes these prompts to itself while it is empty and unfocused (the journal's first day).
    func typingPrompts(_ prompts: [String]) -> Self {
        var composer = self
        composer.prompts = prompts
        return composer
    }

    /// Onboarding's spoken answers: stopping the mic keeps the heard words in the field (and says so).
    /// The answer ends by itself after a pause (F47), so there is no Done button.
    var keepsAnswer = false

    /// F576, the journal's box: the heard words land in the box over the heat row. Nil keeps the bars.
    var heat: Heat?
    /// The journal's page (`journalPage`); nil is the conversation bar every other host keeps.
    var page: WritingPage?
    /// Whether the journal's page is open (the host's): set by a tap into the bar, cleared by done or discard.
    var pageOpen: Binding<Bool>?
    /// The page's discard ("close" while it is empty); the host confirms when there are words.
    var onDiscard: () -> Void = {}

    /// What the bar becomes once there are words: the page's margin, and the date above the words.
    struct WritingPage: Equatable {
        let margin: CGFloat
        let heading: String
    }

    /// The journal's bar: "new journal" at rest, a writing page once tapped open, a done corner and a discard.
    func journalPage(margin: CGFloat, heading: String, open: Binding<Bool>, discard: @escaping () -> Void) -> Self {
        var composer = self
        composer.placeholder = "new journal"
        composer.fieldLabel = "new journal"
        composer.page = WritingPage(margin: margin, heading: heading)
        composer.pageOpen = open
        composer.onDiscard = discard
        return composer
    }

    /// The page is open and typing: the journal's bar is the writing page (the host gives it the room).
    /// It follows the open state, never the words: one keystroke doesn't take over the screen, and
    /// deleting back to empty doesn't close it (J2).
    static func isWriting(mode: Mode, open: Bool) -> Bool {
        mode == .muted && open
    }

    /// The page's discard control: "close" while there is nothing to lose, "discard" once there are words.
    static func discardWord(text: String) -> String {
        text.isEmpty ? "close" : "discard"
    }

    /// Onboarding's spoken answers (the questions, getting ready): the ear ends an answer after a
    /// pause and the words go in; the bars follow `level`, read live each frame.
    func voiceAnswer(level: @escaping () -> Double?) -> Self {
        var composer = self
        composer.keepsAnswer = true
        composer.levelSource = level
        return composer
    }

    @FocusState private var focused: Bool
    /// Counts the bar's sends: each one gives the field a new identity (F513).
    @State private var fieldReset = 0
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A 32 control with 12 above and below: the 56 bar.
    private static let growth = RFieldGrowth(
        style: .composerText,
        restHeight: RDimension.sizeControlSmall + 2 * RDimension.space3
    )

    private var isSend: Bool {
        mode == .muted && !text.isEmpty
    }

    private var isWriting: Bool {
        page != nil && Self.isWriting(mode: mode, open: pageOpen?.wrappedValue ?? false)
    }

    /// The bar's row beside its corner; the page stacks them, so the words get the whole width.
    /// One layout that changes, so the field (and the keyboard) stays through the growth.
    private var layout: AnyLayout {
        isWriting
            ? AnyLayout(VStackLayout(alignment: .trailing, spacing: RDimension.space0))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: RDimension.space3))
    }

    /// Whether the corner button is there: always with voice; without it, only as the send.
    static func showsCorner(voice: Bool, mode: Mode, text: String) -> Bool {
        voice || (mode == .muted && !text.isEmpty)
    }

    /// What a tap on the corner does: send the words, or switch between talking and typing.
    /// Without voice there is nothing to switch to, so only the send.
    enum CornerTap: Equatable {
        case send
        case toggle(to: Mode)
        case none
    }

    static func cornerTap(voice: Bool, mode: Mode, text: String) -> CornerTap {
        if mode == .muted, !text.isEmpty {
            return .send
        }
        guard voice else { return .none }
        return .toggle(to: mode == .muted ? .listening : .muted)
    }

    /// The bar's field is made new by every send, and by nothing else (F513; `RGrowingField.resetID`).
    static func fieldReset(after tap: CornerTap, from reset: Int) -> Int {
        tap == .send ? reset + 1 : reset
    }

    /// Listening and thinking light the bar's edge and glow.
    private var isLit: Bool {
        mode == .listening || mode == .thinking
    }

    var body: some View {
        layout {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
            // the resume mic and the corner share one 32 slot and one inset, so their centres line up (F49)
            HStack(spacing: RDimension.space1) {
                if keepsAnswer, voice, isSend {
                    resumeButton
                }
                cornerButton
            }
            .padding(.top, RDimension.space3)
            .padding(.bottom, max(
                RDimension.space3,
                Self.growth.bottomInset(centring: RDimension.sizeControlSmall, at: dynamicTypeSize)
            ))
            // the page runs down to its host's edge, which in the shell sits a little under the keyboard's top
            .padding(.bottom, isWriting ? RDimension.space5 : RDimension.space0)
        }
        .padding(.leading, isWriting ? page?.margin ?? Self.leadingInset : Self.leadingInset)
        .padding(.trailing, isWriting ? page?.margin ?? RDimension.space3 : RDimension.space3)
        .frame(minHeight: Self.growth.restHeight, maxHeight: isWriting ? .infinity : nil)
        .background {
            ZStack {
                Group {
                    if look == .paper {
                        RComposerPaperSurface(isLit: isLit)
                    } else {
                        surface
                    }
                }
                .opacity(isWriting ? 0 : 1)
                if page != nil {
                    // your words are the page: the bar's corners open out into the canvas
                    RShape.rect(isWriting ? RDimension.space0 : RDimension.radiusComposer)
                        .fill(RColor.backgroundCanvas)
                        .opacity(isWriting ? 1 : 0)
                }
            }
        }
        // F257: the listening glow, a layer behind the bar (never inside it); the glass and rim over it
        .rListeningGlow(Self.glows(mode: mode, heat: heat)) { levelSource?() ?? level }
        .contentShape(RShape.rect(RDimension.radiusComposer))
        .onTapGesture {
            if mode == .speaking {
                onInterrupt()
            }
        }
        .onChange(of: mode) { old, new in
            // leaving muted drops the keyboard; coming back never raises it unasked
            if new != .muted {
                focused = false
            }
            if let word = Self.transitionAnnouncement(from: old, to: new, keepsAnswer: keepsAnswer, text: text) ?? stateWord(new) {
                AccessibilityNotification.Announcement(word).post()
            }
        }
        // the journal's page opens when the bar takes focus (a tap on "new journal")
        .onChange(of: focused) { _, now in
            onFocus(now)
            if now, page != nil, let pageOpen, !pageOpen.wrappedValue {
                pageOpen.wrappedValue = true
            }
        }
        // and closing it (done, discard) takes the keyboard with it
        .onChange(of: pageOpen?.wrappedValue ?? false) { _, open in
            if !open {
                focused = false
            }
        }
        .sensoryFeedback(trigger: mode) { old, new in
            if new == .listening {
                return RHaptic.listenStart
            }
            if old == .listening {
                return RHaptic.listenStop
            }
            return old == .speaking ? RHaptic.turn : nil
        }
    }

    // MARK: Content

    static func transitionAnnouncement(from old: Mode, to new: Mode, keepsAnswer: Bool, text: String) -> String? {
        guard keepsAnswer, old == .listening, new == .muted, !text.isEmpty else { return nil }
        return String(localized: "stopped listening. your words are in the field.")
    }

    private func resumeListening() {
        mode = .listening
    }

    @ViewBuilder private var content: some View {
        if mode == .muted {
            if page == nil, RLongText.isLong(text) {
                RLongTextCard(variant: .composer, text: text, clear: { text = "" })
                    // the pill fills the bar's height, so it stays centred when the corner column grows with text size
                    .frame(minHeight: Self.growth.restHeight, maxHeight: .infinity)
                    .onAppear { focused = false }
            } else {
                VStack(alignment: .leading, spacing: RDimension.space0) {
                    if isWriting, let page {
                        HStack(alignment: .firstTextBaseline, spacing: RDimension.space3) {
                            Text(page.heading)
                                .rText(.label)
                                .foregroundStyle(RColor.textLabel)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            discardButton
                        }
                        .padding(.top, RDimension.space4)
                        .rBlurReplace()
                    }
                    if page == nil {
                        RGrowingField(
                            label: fieldLabel,
                            placeholder: placeholder,
                            text: $text,
                            style: .composerText,
                            growth: Self.growth,
                            focused: $focused,
                            prompts: prompts,
                            resetID: fieldReset
                        )
                    } else {
                        RWritingField(
                            label: fieldLabel,
                            placeholder: placeholder,
                            text: $text,
                            style: .composerText,
                            growth: Self.growth,
                            focused: $focused,
                            isPage: isWriting
                        )
                    }
                }
                .transition(.opacity)
            }
        } else if mode == .listening, let heat {
            RVoiceHeatContent(
                heat: heat, level: levelSource, textInset: Self.growth.textInset, restHeight: Self.growth.restHeight,
                lineHeight: Self.growth.lineHeight(at: dynamicTypeSize)
            )
        } else {
            HStack(alignment: .top, spacing: RDimension.space3) {
                // centred on the first line when the words wrap at large sizes
                indicator
                    .frame(height: Self.growth.lineHeight(at: dynamicTypeSize))
                Text(stateWord(mode) ?? "")
                    .rText(.composerText)
                    // Paper's state lines are text.tertiary (1F6J-0 "listening…", 1F7Q-0 "retro is speaking…")
                    .foregroundStyle(contrast == .increased ? RColor.textSecondary : RColor.textTertiary)
                    .contentTransition(.interpolate)
            }
            .padding(.vertical, Self.growth.textInset)
            .animation(reduceMotion ? nil : RMotion.standard(RNumber.motionDurationSlow), value: mode)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(stateWord(mode) ?? "")
            .accessibilityHint(mode == .speaking ? "double-tap to cut in" : "")
            .transition(.opacity)
        }
    }

    /// The writing page's way out: "close" while empty, "discard" (the host confirms) once there are words.
    private var discardButton: some View {
        Button(action: onDiscard) {
            Text(LocalizedStringKey(Self.discardWord(text: text)))
                .rText(.label)
                .foregroundStyle(RColor.textLabel)
                .padding(.vertical, RDimension.space2)
                .contentShape(Rectangle())
        }
        .rPress(kind: .dim)
        .padding(.vertical, -RDimension.space2)
        .accessibilityLabel(text.isEmpty ? "close journal" : "discard journal")
        .accessibilityIdentifier("journal.discard")
    }

    /// The bars while someone speaks; three dots while Retro thinks (the bars settle into them).
    private var indicator: some View {
        Group {
            switch mode {
            case .listening:
                if let levelSource {
                    // the ear's meter, read every frame so the bars move with the voice (F52)
                    TimelineView(.animation) { _ in
                        RWaveform(mode: .listening, level: levelSource())
                    }
                } else {
                    RWaveform(mode: .listening, level: level)
                }
            case .speaking:
                RWaveform(mode: .speaking, level: level)
            case .thinking:
                RPendingDots(diameter: RDimension.sizeVoiceThinkingDot)
                    .foregroundStyle(RColor.voiceListening)
                    .frame(height: RDimension.sizeIconDefault)
            case .muted:
                EmptyView()
            }
        }
        .transition(reduceMotion ? AnyTransition.opacity : AnyTransition(.blurReplace))
    }

    private func stateWord(_ mode: Mode) -> String? {
        switch mode {
        case .listening: "listening…"
        case .speaking: "retro is speaking…"
        case .thinking: "thinking…"
        case .muted: nil
        }
    }

    // MARK: Corner button

    /// The mic that resumes talking beside the lit send: the corner's 32 circle, so it sits on its centre.
    private var resumeButton: some View {
        Button(action: resumeListening) {
            ZStack {
                Circle().fill(RColor.surfaceWash)
                RSymbol(name: "mic", tint: RColor.iconDefault, weight: .medium, glyphScale: 0.74) // literal-ok: as the corner's mic
            }
            .frame(width: RDimension.sizeControlSmall, height: RDimension.sizeControlSmall)
            .contentShape(Circle().inset(by: (RDimension.sizeControlSmall - RDimension.sizeTouchTarget) / 2))
        }
        .rPress(small: true)
        .accessibilityLabel(Text("resume listening"))
    }

    private var cornerButton: some View {
        Button(action: cornerAction) {
            ZStack {
                Circle()
                    .fill(RColor.surfaceWash)
                    .opacity(isSend ? 0 : 1)
                // send rises in: scale 0.86 → 1, blur 4 → 0, on popover (composer.md)
                Color.clear
                    .rLit()
                    .opacity(isSend ? 1 : 0)
                    .scaleEffect(isSend || reduceMotion ? 1 : RNumber.motionScalePopoverFrom)
                    .blur(radius: isSend || reduceMotion ? 0 : RDimension.motionAppearBlurFrom / 2) // literal-ok: half the appear blur (4)
                if DesignV2.inkIcons, let glyph = RGlyph(symbol: cornerSymbol) {
                    // one ink icon whose glyph changes (PLAN.md §2.5); while it listens the mic breathes (D7)
                    RIcon(
                        glyph,
                        tint: isSend ? RColor.glowPrimaryForeground : RColor.iconDefault,
                        weight: .medium,
                        ambient: mode == .listening && !isSend
                    )
                } else {
                    // Paper's 18 marks, as the composer's mic (C12, C13)
                    RSymbol(
                        name: cornerSymbol,
                        tint: isSend ? RColor.glowPrimaryForeground : RColor.iconDefault,
                        weight: .medium,
                        glyphScale: 0.74 // literal-ok: 18 × 0.82 in the 20 frame
                    )
                    .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: RDimension.sizeControlSmall, height: RDimension.sizeControlSmall)
            .contentShape(Circle().inset(by: (RDimension.sizeControlSmall - RDimension.sizeTouchTarget) / 2))
        }
        .rPress(small: true, haptic: isSend ? RHaptic.press : nil)
        // without voice the empty corner keeps its frame, so the field never reflows as send rises
        .opacity(showsCorner ? 1 : 0)
        .allowsHitTesting(showsCorner)
        .accessibilityHidden(!showsCorner)
        .animation(reduceMotion ? RMotion.standard(RNumber.motionDurationFast) : RMotion.popover, value: isSend)
        .animation(RMotion.standard(RNumber.motionDurationFast), value: mode)
        .accessibilityLabel(cornerLabel)
    }

    private var showsCorner: Bool {
        Self.showsCorner(voice: voice, mode: mode, text: text)
    }

    private var cornerSymbol: String {
        if isSend {
            return page == nil ? "arrow.up" : "checkmark"
        }
        return Self.micSymbol(mode: mode, ink: DesignV2.inkIcons, invites: heat != nil)
    }

    /// Ink shows the mic's state (D3: slashed when muted); the SF corner showed what a tap would do.
    /// The journal's box (F576) is typed in first, so at rest its mic is an invitation, never slashed; while it
    /// listens the corner is what it is everywhere else (SF: the slash a tap would bring; ink: the breathing mic).
    static func micSymbol(mode: Mode, ink: Bool, invites: Bool = false) -> String {
        if invites, mode == .muted {
            return "mic"
        }
        return (mode == .muted) == ink ? "mic.slash" : "mic"
    }

    private var cornerLabel: String {
        Self.cornerLabel(isSend: isSend, mode: mode, speaking: speakingCornerLabel, completes: page != nil)
    }

    /// The corner while Retro speaks switches to typing, by default.
    static let typeInstead = "type instead"

    /// The corner's VoiceOver name: what a tap on it does in this state.
    /// On the journal's page the words aren't sent to anyone: the corner completes the journal.
    static func cornerLabel(isSend: Bool, mode: Mode, speaking: String, completes: Bool = false) -> String {
        if isSend {
            return completes ? "done, complete journal" : "send"
        }
        switch mode {
        case .muted:
            return "talk instead"
        case .speaking:
            return speaking
        case .listening, .thinking:
            return "stop listening, type instead"
        }
    }

    private func cornerAction() {
        switch Self.cornerTap(voice: voice, mode: mode, text: text) {
        case .send:
            onSend(text)
            text = ""
            if page != nil {
                // the journal is finished: the page closes and the keyboard goes with it
                focused = false
                pageOpen?.wrappedValue = false
            } else {
                // F513: the sent words leave the box. The new field takes the focus the old one had, on the
                // next turn (it isn't there to take it until this change is drawn), so the keyboard stays up.
                let keep = focused
                fieldReset = Self.fieldReset(after: .send, from: fieldReset)
                if keep {
                    Task { @MainActor in focused = true }
                }
            }
        case let .toggle(to):
            mode = to
        case .none:
            break
        }
    }

    // MARK: Surface

    /// Raised white in every state; listening and thinking add the edge and the glows outside.
    private var surface: some View {
        let shape = RShape.rect(RDimension.radiusComposer)
        return ZStack {
            Color.clear
                .rRaised(RDimension.radiusComposer)
                .opacity(isLit ? 0 : 1)
            ZStack {
                // the one listening glow is F257's, behind the bar (`rListeningGlow`); the four pale Paper glows that
                // used to sit here drew under it and are gone (founder, 16 Nov: only his Glow Lab pick)
                shape.fill(RColor.backgroundRaised)
                    .shadow(color: RColor.depthShadowContact, radius: 1, y: 1) // literal-ok: Paper's contact 0 1 2
                shape.strokeBorder(RColor.depthStrokeInnerTop, lineWidth: RDimension.sizeBorderDefault)
                    .mask(alignment: .top) { Rectangle().frame(height: RDimension.sizeBorderDefault) }
                shape.stroke(RColor.glowPrimaryRing, lineWidth: RDimension.sizeBorderHairline)
            }
            .opacity(isLit ? 1 : 0)
            // Increase Contrast: a 1pt border.control ring at rest (voice-composer.md)
            if contrast == .increased, !isLit {
                shape.strokeBorder(RColor.borderControl, lineWidth: RDimension.sizeBorderDefault)
            }
        }
        .animation(RMotion.standard(RNumber.motionDurationSlow), value: isLit)
    }
}

#if DEBUG
/// Every state part 07 and JR-1 draw, at rest (the bars in Paper's shape), then a live bar to
/// play with: the fake level moves the bars, and the corner button mutes, talks and sends.
struct RVoiceComposerGallery: View {
    @State private var live: RVoiceComposer.Mode = .listening
    @State private var liveText = ""
    @State private var typed = "i think it's the 9am standup. i dread it, every week."
    @State private var grown = "i think it's the 9am standup. i dread it, every week. it's not the "
        + "work, it's having to say what i did yesterday out loud before coffee."
    @State private var none = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDimension.space10) {
                still(.listening, $none)
                still(.speaking, $none)
                still(.muted, $none)
                still(.muted, $typed)
                still(.thinking, $none)
                still(.muted, $grown)
                TimelineView(.animation) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    // a fake voice: two slow sines, 0…1
                    let level = (sin(t * 5) * sin(t * 1.3) + 1) / 2 // literal-ok: debug-only fake level
                    RVoiceComposer(mode: $live, text: $liveText, level: live == .muted ? nil : level)
                }
                HStack(spacing: RDimension.space2) {
                    Button("listen") { live = .listening }
                    Button("speak") { live = .speaking }
                    Button("think") { live = .thinking }
                    Button("mute") { live = .muted }
                }
                .rText(.label)
                .foregroundStyle(RColor.textLink)
            }
            .padding(RDimension.spaceScreenMargin)
            .padding(.vertical, RDimension.space8)
        }
        .background(RColor.backgroundCanvas)
    }

    private func still(_ mode: RVoiceComposer.Mode, _ text: Binding<String>) -> some View {
        RVoiceComposer(mode: .constant(mode), text: text)
    }
}

#Preview("voice composer") { RVoiceComposerGallery() }
#endif
