//
//  V4Bar.swift
//  Retro Demo (DEBUG only): v4's bar (barV3, F649), one pair at the foot of the screen: a pill 217 wide, a 56 circle,
//  a 56 button, 8 apart, height 56.
//  On the grid and an earlier page: the field ("new journal", "add to this journal…") and the lit button (plus, or the
//  mic); no pen (N1). In a session: the pill shows the bars, the title and "retro · 0:19" or "listening · 1:45", the
//  circle pauses, the button stops (calm, no red). It glows behind the pill when he talks. T1 A (7 Dec, "5. A"): a tap
//  on the pill turns it into the field, over the pause slot; Retro holds while he types and writes back.
//  Also the key sheet: the demo's one setting, the OpenAI key, pasted once into the keychain.
//
#if DEBUG
import SwiftUI
import UIKit

/// N22: the session pill's field. Return is handed to `onReturn` and the keyboard stays up; the field reports its own
/// focus both ways, so a scroll or a tap out (which lower the keyboard) still turns the pill back to voice.
struct V4KeepField: UIViewRepresentable {
    let placeholder: String
    @Binding var text: String
    @Binding var focused: Bool
    let onReturn: () -> Void

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.delegate = context.coordinator
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        // N43: under one start/stop there's no send anywhere, so the key is a plain return (it still puts the line in)
        field.returnKeyType = V4TalkButton.current == .today ? .send : .default
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        if field.text != text { field.text = text }
        field.placeholder = placeholder
        field.textColor = UIColor(V4Look.text)
        if focused, !field.isFirstResponder {
            // N23 `host`: the page starts its lift now, a beat before the keyboard, so the bar is never under it
            if V4BarMove.current == .host {
                DispatchQueue.main.async { NotificationCenter.default.post(name: V4BarMove.keyboardComing, object: nil) }
            }
            DispatchQueue.main.async { if context.coordinator.parent.focused { field.becomeFirstResponder() } }
        } else if !focused, field.isFirstResponder {
            DispatchQueue.main.async { if !context.coordinator.parent.focused { field.resignFirstResponder() } }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: V4KeepField
        init(_ parent: V4KeepField) { self.parent = parent }

        @objc func changed(_ field: UITextField) { parent.text = field.text ?? "" }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            parent.onReturn()
            return false
        }

        func textFieldDidBeginEditing(_ field: UITextField) { if !parent.focused { parent.focused = true } }
        func textFieldDidEndEditing(_ field: UITextField) { if parent.focused { parent.focused = false } }
    }
}

struct V4SessionBar: View {
    let run: V4Run
    let title: String
    /// S4 A: the blank journal's page is the field. The pill keeps the field's focus, its mic and send, but what he
    /// types is drawn on the page, so the pill says "writing" instead of showing the words twice.
    var onPage = false
    let stop: () -> Void

    /// N22: the field's keyboard, kept by `V4KeepField` (UIKit), so Return never lowers it.
    @State private var focused = false
    /// S4 A: the blank page's field (today's SwiftUI one, its Return is a new line), kept in step with `focused`.
    @FocusState private var pageFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// T1 A: the pill widens over the pause slot (217 → 281) on the sheet spring.
    /// Reduce Motion: the width changes at once and only the contents cross-fade (motion-system §8).
    private var merge: Animation? { reduceMotion ? nil : RMotion.sheet }

    private let heatLook = V4HeatLook.current
    /// N39 (13B, "talk only"): one start/stop button; the mute lives inside the pill.
    private let talkButton = V4TalkButton.current
    /// N11 A: the heat glow is up while it's his turn to talk, the same moments today's glow is (S3's settle lowers
    /// it by itself: with no voice the heat glow is only its quiet halo).
    private var heatGlows: Bool {
        heatLook.glows && run.pill == .listening && !run.typing && run.quietEndsAt == nil
    }

    var body: some View {
        HStack(spacing: V4Look.pair) {
            pill
                // N11 A: his voice blooms in the heat map behind the bar (the glow lab's own glow, F257)
                .rListeningGlow(heatGlows, level: { [run] in Double(run.micLevel) })
                .background {
                    V4Glow(amount: !heatLook.glows && run.pill == .listening && !run.typing && run.quietEndsAt == nil ? (run.settled ? V4Look.emberHigh : 1) : 0,
                           warm: Double(run.micLevel))
                        .modifier(V4EmberBreath(on: run.settled && run.quietEndsAt == nil && !run.typing))
                        .padding(.horizontal, -V4Look.glowBleed.width)
                        .padding(.vertical, -V4Look.glowBleed.height)
                        // S3 A: it settles slowly (1.2 s) and wakes quickly (280 ms): his voice must never feel unheard
                        .animation(run.settled ? RMotion.move(RNumber.motionDurationVoicePulse) : RMotion.standard(RNumber.motionDurationSlow),
                                   value: run.settled)
                        .animation(RMotion.standard(V4Look.glowFade), value: run.pill)
                        .animation(RMotion.standard(V4Look.glowFade), value: run.typing)
                        // S1 A: the glow falls in 140 ms when the quiet stop is coming
                        .animation(RMotion.standard(RNumber.motionDurationFast), value: run.quietEndsAt == nil)
                }
            if !run.typing && talkButton == .today {
                Button(action: run.togglePause) {
                    V4Well {
                        Image(systemName: run.isPaused ? "play.fill" : "pause.fill").font(V4Look.symbol(16))
                    }
                }
                .rPress(haptic: RHaptic.press)
                .accessibilityLabel(run.isPaused ? "carry on" : "pause")
                // the well folds into the widening pill: it shrinks and fades as the pill reaches over it
                // (Reduce Motion: it only fades)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.6, anchor: .leading).combined(with: .opacity))
            }
            Button(action: stop) {
                // N45: under one start/stop the stop is the pill's kind of surface (only blue buttons are convex)
                V4Well(ring: true, flat: talkButton != .today) {
                    RShape.rect(V4Look.stopGlyphRadius).frame(width: V4Look.stopGlyph, height: V4Look.stopGlyph)
                }
                .overlay { V4QuietRing(endsAt: run.quietEndsAt) }
            }
            .rPress(haptic: RHaptic.press)
            .accessibilityLabel("end the session")
            // E1: the quiet stop is said, and can be put off, without a touch on the page
            .accessibilityValue(run.quietEndsAt != nil ? "quiet for a while, saving in a moment" : "")
            .accessibilityAction(named: "keep going") { run.keepGoing() }
        }
        .frame(height: V4Look.barHeight)
        // N23: the bar's parts take their place as one group, so a move of the bar (the keyboard's, or the fold's)
        // carries the wells' faces, shadows and rings with their glyphs instead of each settling on its own
        .modifier(V4BarGroup())
        // N23: `-DemoBarMove today` animates the fold on the whole bar; `scoped` gives the fold its own transaction
        // (V4Run), so the keyboard's move is never mixed into the bar's spring
        .animation(V4BarMove.current == .today ? merge : nil, value: run.typing)
        // keyboard down by any cause (a scroll, tapping out, the mic): back to voice
        .onChange(of: focused) { _, now in
            if onPage, pageFocused != now { pageFocused = now }
            if !now { run.endTyping() }
        }
        .onChange(of: pageFocused) { _, now in
            guard onPage else { return }
            if now { focused = true; return }
            // Return on the page drops focus for a moment before onSubmit takes it back
            Task { @MainActor in if !pageFocused { focused = false } }
        }
        .onChange(of: run.typing) { _, now in
            if !now { focused = false }
        }
        .onChange(of: run.focusRequests) { _, _ in
            run.beginTyping()
            focused = true
        }
    }

    private var pill: some View {
        ZStack(alignment: .leading) {
            voice
                // the voice words and bars leave in 140 ms; the field comes in 50 ms later, never both at full
                .opacity(run.typing ? 0 : 1)
                .animation(RMotion.standard(RNumber.motionDurationFast), value: run.typing)
                .allowsHitTesting(!run.typing)
                .accessibilityHidden(run.typing)
            field
                .opacity(run.typing ? 1 : 0)
                .animation(RMotion.standard(RNumber.motionDurationFast).delay(run.typing ? (V4BarMove.current == .host ? V4Look.fieldLagRiding : V4Look.fieldLag) : 0), value: run.typing)
                .allowsHitTesting(run.typing)
                .accessibilityHidden(!run.typing)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .v4ComposeSurface()
    }

    /// N39: the mute inside the pill (A a mic at its trailing end, B the wave itself, C the word "mute").
    @ViewBuilder private var muteInPill: some View {
        switch talkButton {
        case .today, .wave: EmptyView()
        case .mic:
            Button(action: run.togglePause) {
                // N46: on looks on (the accent mic on its pale disc), off looks off (a struck mic, grey, no disc)
                Image(systemName: run.isPaused ? "mic.slash" : "mic.fill")
                    .font(V4Look.symbol(15, .semibold))
                    .foregroundStyle(run.isPaused ? V4Look.label : V4Look.accent)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: V4Look.sendWell, height: V4Look.sendWell)
                    .background(run.isPaused ? .clear : V4Look.accent.opacity(0.14), in: .circle)
                    .frame(width: 44, height: 44) // literal-ok: the 44 pt hit area
                    .contentShape(.circle)
            }
            .rPress(haptic: RHaptic.press)
            .padding(.trailing, V4Look.pair)
            .accessibilityLabel(run.isPaused ? "unmute" : "mute")
        case .word:
            Button(action: run.togglePause) {
                Text(run.isPaused ? "unmute" : "mute")
                    .font(V4Look.geist(13).weight(.medium))
                    .foregroundStyle(run.isPaused ? V4Look.accent : V4Look.label)
                    .contentTransition(.opacity)
                    .padding(.horizontal, V4Look.tileInset)
                    .frame(height: 32) // literal-ok: the chip sits inside the 56 pill
                    .background(V4Look.underlay, in: .capsule)
                    .frame(minHeight: 44) // literal-ok: hit area
                    .contentShape(.rect)
            }
            .rPress(haptic: RHaptic.press)
            .padding(.trailing, V4Look.pair)
        }
    }

    /// The pill while voice runs. A tap turns it into the field.
    private var voice: some View {
        HStack(spacing: RDimension.space0) {
            voiceMain
            muteInPill
        }
        .animation(RMotion.snappy, value: run.isPaused)
    }

    private var voiceMain: some View {
        Button {
            run.beginTyping()
            focused = true
        } label: {
            HStack(spacing: RDimension.space0) {
                Group {
                    if heatLook == .row && (run.pill == .listening || run.pill == .paused) {
                        // N11 B: his voice's last seconds in the heat map's colours, newest at the trailing edge.
                        // N46: muted, the row stays and goes quiet (level 0), so nothing beside it moves
                        RVoiceHeatRow(level: { [run] in run.pill == .listening ? Double(run.micLevel) : 0 })
                    } else {
                        V4Bars(level: run.pill == .listening ? max(run.micLevel, 0.08) : run.pill == .retro ? max(run.retroLevel, 0.1) : 0,
                               color: run.pill == .listening ? (run.settled ? V4Look.waveIdle : V4Look.accent) : run.pill == .retro ? V4Look.text : V4Look.waveIdle)
                    }
                }
                // N46: one width for the slot whatever it holds, so the title never shifts when the row gives way
                .frame(width: heatLook == .row ? V4Look.heatRowWidth : V4Look.group, alignment: .leading)
                // N39 B: the wave is the mute: muted, it is a struck mic in the wave's place
                .opacity(talkButton == .wave && run.isPaused ? 0 : 1)
                .overlay {
                    if talkButton == .wave && run.isPaused {
                        Image(systemName: "mic.slash.fill").font(V4Look.symbol(15, .semibold)).foregroundStyle(V4Look.accent)
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                }
                .frame(width: talkButton == .wave ? 44 : nil, height: talkButton == .wave ? 44 : nil) // literal-ok: the wave's hit area under B
                .contentShape(.rect)
                .onTapGesture { if talkButton == .wave { run.togglePause() } }
                .allowsHitTesting(talkButton == .wave)
                .accessibilityAddTraits(talkButton == .wave ? .isButton : [])
                .accessibilityLabel(talkButton == .wave ? (run.isPaused ? "unmute" : "mute") : "")
                .padding(.leading, talkButton == .wave ? V4Look.fieldInset - (44 - V4Look.group) / 2 : V4Look.fieldInset) // literal-ok: centres the 44 pt wave target on the field's inset
                VStack(alignment: .leading, spacing: V4Look.optical / 2) { // literal-ok: the two lines touch (barV3 1 pt)
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(V4Look.text)
                        .lineLimit(1)
                    Text(sub)
                        .contentTransition(.opacity)
                        .animation(RMotion.standard(RNumber.motionDurationFast), value: run.settled)
                        .font(V4Look.geist(12))
                        .foregroundStyle(V4Look.label)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .padding(.leading, V4Look.tileInset)
                Spacer(minLength: V4Look.pair)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.capsule)
        }
        .rPress(haptic: RHaptic.press)
        .accessibilityElement(children: .combine)
        .accessibilityHint("type into the session")
    }

    /// The pill as the field: what he types, and at its end the mic (back to voice) or, with words in it, send.
    private var field: some View {
        HStack(spacing: V4Look.pair) {
            Group {
                if onPage {
                    // rule 20: Return is a new line on the page; send is the lit circle. The field is drawn on the
                    // page, so here its words and caret are clear and the pill says what's happening
                    TextField("", text: Binding(get: { run.draft }, set: { run.draft = $0 }))
                        .onSubmit {
                            run.draft += "\n"
                            pageFocused = true
                        }
                        .foregroundStyle(.clear)
                        .tint(.clear)
                        .overlay(alignment: .leading) { writingLabel }
                        .focused($pageFocused)
                } else {
                    // N22: the field is UIKit's own, so Return sends and the keyboard never moves (SwiftUI's
                    // TextField gives up the keyboard on Return, and taking it back made the keys drop, the page
                    // jump and the bubble fade)
                    V4KeepField(placeholder: "add to this journal…", text: Binding(get: { run.draft }, set: { run.draft = $0 }),
                                focused: $focused, onReturn: send)
                }
            }
            // O2 A, B: the words start where the one field's do (20 in); today's 18 otherwise
            .padding(.leading, RInputLook.current.usesOneField ? RRetroField.wordsInset : V4Look.fieldInset)
            if talkButton != .today {
                // N43: no send in the journal. The only control is the mic, on or off; what he types goes in on its own
                fieldMic
            } else if RInputLook.current.usesOneField {
                // O2 A, B: the session's pill wears the one field's own well, so the mic and the lit send are the
                // same control here, on the journal and on You
                RRetroWell(lit: hasWords, label: hasWords ? "send" : "back to voice") {
                    if hasWords { send() } else { focused = false }
                }
                .padding(.trailing, RRetroField.wellInset)
            } else {
                Button {
                    if hasWords { send() } else { focused = false }
                } label: {
                    Image(systemName: hasWords ? "arrow.up" : "mic.fill")
                        .font(V4Look.symbol(15, .semibold))
                        .foregroundStyle(hasWords ? RColor.textOnAccent : V4Look.text)
                        .frame(width: V4Look.sendWell, height: V4Look.sendWell)
                        .background(hasWords ? V4Look.accent : V4Look.underlay, in: .circle)
                        .contentTransition(.symbolEffect(.replace))
                }
                // E6: one haptic for the send beat, the line landing (sheetSnap); the press is silent
                .rPress(haptic: hasWords ? nil : RHaptic.press)
                .padding(.trailing, V4Look.pair)
                .accessibilityLabel(hasWords ? "send" : "back to voice")
                .animation(reduceMotion ? nil : RMotion.snappy, value: hasWords)
            }
        }
    }

    private var hasWords: Bool { !run.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// N43: how long he stops typing before the line goes in on its own (designed: longer than a pause between words,
    /// shorter than a pause to think).
    private static let idleSend: Duration = .milliseconds(1600)

    /// N43: while typing the mic is off (Retro holds), so the pill's end shows the struck mic. Tap it: anything typed
    /// goes in, the keyboard drops and the mic is on again. A and B as the glyph, C as the word.
    @ViewBuilder private var fieldMic: some View {
        let micOff = run.isPaused
        Button(action: micOn) {
            Group {
                if talkButton == .word {
                    Text(micOff ? "unmute" : "mute")
                        .font(V4Look.geist(13).weight(.medium))
                        .padding(.horizontal, V4Look.tileInset)
                        .frame(height: 32) // literal-ok: the chip sits inside the 56 pill
                        .background(V4Look.underlay, in: .capsule)
                } else {
                    // N46: the same two states as the pill's mic: on lit, off struck and grey
                    Image(systemName: micOff ? "mic.slash" : "mic.fill")
                        .font(V4Look.symbol(15, .semibold))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: V4Look.sendWell, height: V4Look.sendWell)
                        .background(micOff ? .clear : V4Look.accent.opacity(0.14), in: .circle)
                }
            }
            .foregroundStyle(micOff ? V4Look.label : V4Look.accent)
            .frame(minWidth: 44, minHeight: 44) // literal-ok: the 44 pt hit area
            .contentShape(.rect)
        }
        .rPress(haptic: RHaptic.press)
        .padding(.trailing, V4Look.pair)
        .accessibilityLabel(micOff ? "turn the mic on" : "mute")
        // N43: he stops typing, the line goes in; each new key restarts the wait
        .task(id: run.draft) {
            guard run.typing, hasWords else { return }
            try? await Task.sleep(for: Self.idleSend)
            guard !Task.isCancelled, run.typing, hasWords else { return }
            run.send(run.draft)
            run.draft = ""
        }
    }

    /// N43: the mic, from the field: what's typed goes in first, then voice comes back with the mic on.
    private func micOn() {
        if hasWords {
            run.send(run.draft)
            run.draft = ""
        }
        focused = false
        run.endTyping()
        if run.isPaused { run.togglePause() }
    }

    /// Rule 19: the merged pill on the blank page: "new journal / writing · 0:12" after a caret glyph.
    private var writingLabel: some View {
        HStack(spacing: V4Look.pair) {
            Image(systemName: "character.cursor.ibeam")
                .font(V4Look.symbol(15, .medium))
                .foregroundStyle(V4Look.accent)
            VStack(alignment: .leading, spacing: V4Look.optical / 2) { // literal-ok: the two lines touch (barV3 1 pt)
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(V4Look.text)
                Text("writing · \(Duration.seconds(run.elapsed).formatted(.time(pattern: .minuteSecond)))")
                    .font(V4Look.geist(12))
                    .foregroundStyle(V4Look.label)
                    .monospacedDigit()
            }
            .lineLimit(1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Send: the field empties in the same frame and keeps the keyboard. Return on an empty field goes back to voice.
    private func send() {
        guard hasWords else {
            focused = false
            return
        }
        run.send(run.draft)
        run.draft = ""
        focused = true
    }

    private var sub: String {
        let clock = Duration.seconds(run.elapsed).formatted(.time(pattern: .minuteSecond))
        let drafted = !run.typing && !run.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let kept = drafted ? "draft kept · " : ""
        switch run.pill {
        case .connecting: return "connecting…"
        case .retro: return "\(kept)retro · \(clock)"
        case .listening:
            if run.quietEndsAt != nil { return "quiet · \(clock)" }
            return run.settled ? "\(kept)still here · \(clock)" : "\(kept)listening · \(clock)"
        case .paused:
            if talkButton != .today { return "muted · \(clock)" }
            return drafted ? "draft kept · paused" : "paused"
        case .ended: return "saved · \(run.minutes) min"
        }
    }
}

/// S3 A: the settled glow breathes, slow and small, so a quiet bar is alive but never calls for him.
/// Reduce Motion: it holds still at the ember.
struct V4EmberBreath: ViewModifier {
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if on && !reduceMotion {
            content.phaseAnimator([false, true]) { view, low in
                view.opacity(low ? V4Look.emberLow / V4Look.emberHigh : 1)
            } animation: { _ in
                RMotion.move(V4Look.emberBreath)
            }
        } else {
            content
        }
    }
}

/// S1 A: the stop button's ring fills over the last 3 s before a quiet stop; when full, the session ends as stop does.
struct V4QuietRing: View {
    let endsAt: Date?

    var body: some View {
        if let endsAt {
            // N23 ("the blue ring floats for a second. It's not anchored to the component"): the ring was drawn by a
            // TimelineView, which redraws each frame at the button's final place, so while the bar moved with the
            // keyboard it hung where the bar was going. Now the fill is one linear animation on the ring itself,
            // so it rides with the stop button wherever the bar goes.
            V4QuietRingFill(endsAt: endsAt)
                .id(endsAt)
                .transition(.opacity.animation(RMotion.standard(RNumber.motionDurationFast)))
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
    }
}

private struct V4QuietRingFill: View {
    let endsAt: Date
    @State private var filled: Double = 0

    var body: some View {
        Circle()
            .trim(from: 0, to: filled)
            .stroke(V4Look.accent, style: StrokeStyle(lineWidth: RDimension.sizeBorderRing, lineCap: .round))
            .rotationEffect(.degrees(-90))
            // just outside the well's own edge
            .padding(-RDimension.sizeBorderDefault)
            .onAppear {
                let left = max(endsAt.timeIntervalSinceNow, 0)
                filled = min(max(1 - left / DemoVoiceSession.quietWarning, 0), 1)
                withAnimation(RMotion.clock(left)) { filled = 1 }
            }
    }
}

/// The bar when nothing is running: the field and the lit button (N1: no pencil; the jot wrote nowhere).
/// On the grid the field starts a new journal by voice. On an earlier session's page (`writes`) it types: the line goes
/// into that session's thread and Retro writes a short reply (T1 A, "saved"); the lit mic still starts a session.
struct V4ComposeBar: View {
    let placeholder: String
    /// "plus" on the grid, "mic" on an earlier page.
    var lit = "plus"
    /// True while the keyboard is up in the field (the page steps the carry-on row aside).
    @Binding var jotting: Bool
    var saved: (title: String, minutes: Int)?
    var writes: ((String) -> Void)?
    let talk: () -> Void
    /// N36: the lit circle's place on screen, so a new journal can grow out of it and go back into it.
    var litFrame: ((CGRect) -> Void)? = nil
    /// N36: the circle is an empty place while the journal that grew out of it is open.
    var litOut = false

    @State private var jot = ""
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(placeholder: String, lit: String = "plus", jotting: Binding<Bool>, saved: (title: String, minutes: Int)? = nil,
         writes: ((String) -> Void)? = nil, talk: @escaping () -> Void) {
        self.placeholder = placeholder
        self.lit = lit
        _jotting = jotting
        self.saved = saved
        self.writes = writes
        self.talk = talk
    }

    /// N36: report the lit circle's place, and empty it while its journal is out.
    func litCircle(frame: @escaping (CGRect) -> Void, out: Bool) -> Self {
        var bar = self
        bar.litFrame = frame
        bar.litOut = out
        return bar
    }

    /// N35: the glyph in the lit circle beside "new journal" (`-DemoPlus today|A|B|C`); the circle stays as it is,
    /// and the mic on an earlier page is untouched.
    private var litSymbol: String { lit == "plus" ? V4PlusLook.current.symbol : "mic.fill" }

    var body: some View {
        HStack(spacing: V4Look.pair) {
            field
            Button(action: talk) {
                Image(systemName: litSymbol)
                    .font(V4Look.symbol(20, .semibold))
                    .frame(width: V4Look.barHeight, height: V4Look.barHeight)
                    .rLit(V4Look.barRadius)
            }
            .rPress(haptic: RHaptic.press)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { litFrame?($0) }
            .opacity(litOut ? 0 : 1)
            .accessibilityLabel(lit == "plus" ? "new journal, by voice" : "talk")
        }
        .frame(height: V4Look.barHeight)
        // N22: Return drops focus for a moment before send() takes it back; only a real lowering ends jotting
        .onChange(of: focused) { _, now in
            if now { jotting = true; return }
            Task { @MainActor in if !focused { jotting = false } }
        }
    }

    @ViewBuilder private var field: some View {
        HStack(spacing: V4Look.pair) {
            if let saved, writes == nil {
                Image(systemName: "checkmark").font(V4Look.symbol(14, .semibold)).foregroundStyle(V4Look.text)
                VStack(alignment: .leading, spacing: V4Look.optical / 2) { // literal-ok: the two lines touch (barV3 1 pt)
                    Text(saved.title).font(.subheadline.weight(.medium)).foregroundStyle(V4Look.text).lineLimit(1)
                    Text("saved · \(saved.minutes) min").font(V4Look.geist(12)).foregroundStyle(V4Look.label)
                }
                Spacer(minLength: 0)
            } else if writes != nil {
                TextField(placeholder, text: $jot)
                    .font(.body)
                    .foregroundStyle(V4Look.text)
                    .focused($focused)
                    .submitLabel(.send)
                    .onSubmit(send)
                if hasWords {
                    Button(action: send) {
                        Image(systemName: "arrow.up")
                            .font(V4Look.symbol(15, .semibold))
                            .foregroundStyle(RColor.textOnAccent)
                            .frame(width: V4Look.sendWell, height: V4Look.sendWell)
                            .background(V4Look.accent, in: .circle)
                    }
                    // E6: the line landing is the send's one haptic
                    .rPress()
                    .accessibilityLabel("send")
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
                }
            } else {
                Text(placeholder).font(.body).foregroundStyle(V4Look.label)
                Spacer(minLength: 0)
            }
        }
        .padding(.leading, V4Look.fieldInset)
        .padding(.trailing, hasWords ? V4Look.pair : V4Look.fieldInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .v4ComposeSurface()
        .contentShape(.capsule)
        .onTapGesture {
            if writes != nil {
                focused = true
            } else if saved == nil {
                talk()
            }
        }
        .animation(reduceMotion ? nil : RMotion.snappy, value: hasWords)
        .animation(RMotion.standard(RNumber.motionDurationExpand), value: saved?.title)
    }

    private var hasWords: Bool { writes != nil && !jot.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Send keeps the keyboard up, so he can write the next line; Return on an empty field lowers it.
    private func send() {
        guard hasWords, let writes else {
            focused = false
            return
        }
        writes(jot)
        jot = ""
        focused = true
    }
}

/// The one thing the demo needs: an OpenAI key, pasted once, kept in this phone's keychain. Or a preview without it.
struct V4KeySheet: View {
    /// true: play the preview in the phone's voice.
    let done: (Bool) -> Void

    @State private var pasted = ""
    @State private var refused = false

    init(done: @escaping (Bool) -> Void) {
        self.done = done
    }

    var body: some View {
        VStack(alignment: .leading, spacing: V4Look.item) {
            Text("talk with retro")
                .font(V4Look.ink(22))
                .foregroundStyle(V4Look.text)
            Text("retro talks to openai straight from this phone. paste an openai api key once: it stays in this app’s keychain, on this phone only.")
                .font(.subheadline)
                .foregroundStyle(V4Look.label)
                .fixedSize(horizontal: false, vertical: true)
            SecureField("sk-…", text: $pasted)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.body)
                .padding(.horizontal, V4Look.tileInset)
                .frame(height: RDimension.sizeControlLarge)
                .rSecondary(RDimension.sizeControlLarge / 2)
            if refused {
                Text("that doesn’t look like an openai key (it starts with sk-).")
                    .font(V4Look.geist(12))
                    .foregroundStyle(RColor.textSecondary)
            }
            HStack(spacing: V4Look.pair) {
                Button("paste") { pasted = UIPasteboard.general.string ?? pasted }
                    .font(.body.weight(.medium))
                    .foregroundStyle(V4Look.text)
                    .frame(maxWidth: .infinity)
                    .frame(height: RDimension.sizeControlLarge)
                    .rSecondary(RDimension.sizeControlLarge / 2)
                Button("save and start") {
                    if DemoKeyStore.save(pasted.trimmingCharacters(in: .whitespacesAndNewlines)) {
                        pasted = ""
                        done(false)
                    } else {
                        refused = true
                    }
                }
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(height: RDimension.sizeControlLarge)
                .rLit(RDimension.sizeControlLarge / 2)
            }
            .buttonStyle(.plain)
            Button("no key yet: preview it in the phone’s voice") { done(true) }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(V4Look.accent)
                .frame(maxWidth: .infinity)
                .padding(.top, V4Look.inside)
        }
        .padding(V4Look.gutter)
        .presentationBackground(V4Look.canvas)
    }
}
#endif


/// N23 ("the blue ring ... floats for a second. It's not anchored to the component"): how the bar's fold is animated.
enum V4BarMove: String {
    /// today (the default, with the bar grouped by `V4BarGroup`): the bar's spring on the whole bar, the system moves
    /// it with the keyboard.
    /// scoped: the fold has its own transaction. host: scoped, and the page's host keeps one size and lifts the page
    /// by the keyboard's height itself, in one SwiftUI transaction.
    case today, scoped, host

    /// N23 `host`: posted as the field asks for the keyboard, before UIKit raises it.
    static let keyboardComing = Notification.Name("V4BarMove.keyboardComing")

    static let current: V4BarMove = {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-DemoBarMove"), index + 1 < args.count else { return .today }
        return V4BarMove(rawValue: args[index + 1]) ?? .today
    }()
}

/// N23: `.geometryGroup()` on the bar unless `-DemoBarGroup off`.
struct V4BarGroup: ViewModifier {
    static let on = !(ProcessInfo.processInfo.arguments.firstIndex(of: "-DemoBarGroup").map {
        ProcessInfo.processInfo.arguments.indices.contains($0 + 1) && ProcessInfo.processInfo.arguments[$0 + 1] == "off"
    } ?? false)

    func body(content: Content) -> some View {
        if Self.on { content.geometryGroup() } else { content }
    }
}


/// N35 ("we want the blue lit circle with a different icon inside it"): the glyph that starts a new journal says
/// what happens next, a talk, in place of the plus (which reads as "add a file"). The lit circle is unchanged.
/// `-DemoPlus today|A|B|C`, read once at launch; today's plus stays the default.
/// N36 ("the card should emerge from the blue button ... if nothing is typed, it should go back into the new button.
/// And if something is typed or something is discussed, then we have it inside the cards"). tile (default): S4 A as
/// built, a blank tile is born in "earlier" and the page grows out of it. button: the page grows out of the lit
/// circle; with nothing said it shrinks back into it, and with something said it lands in a new top tile.
enum V4BornFrom: String {
    case tile, button

    static let current: V4BornFrom = {
        let args = DemoPicks.arguments
        guard let index = args.firstIndex(of: "-DemoBorn"), index + 1 < args.count else { return .tile }
        return V4BornFrom(rawValue: args[index + 1]) ?? .tile
    }()
}

enum V4PlusLook: String {
    /// Today: the plus.
    case today
    /// A: a voice waveform: you are about to talk.
    case wave = "A"
    /// B: a chat bubble with three dots: a conversation is about to start.
    case bubble = "B"
    /// C: two bubbles: you and Retro, back and forth.
    case talk = "C"

    var symbol: String {
        switch self {
        case .today: "plus"
        case .wave: "waveform"
        case .bubble: "ellipsis.bubble.fill"
        case .talk: "bubble.left.and.bubble.right.fill"
        }
    }

    static let current: V4PlusLook = {
        let args = DemoPicks.arguments
        guard let index = args.firstIndex(of: "-DemoPlus"), index + 1 < args.count else { return .today }
        return V4PlusLook(rawValue: args[index + 1]) ?? .today
    }()
}

#if DEBUG
/// N36: the lit circle's face, which comes in as a new journal with nothing in it shrinks back into the circle (and
/// goes out as one grows from it).
struct V4LitFace: View {
    var body: some View {
        Image(systemName: V4PlusLook.current.symbol)
            .font(V4Look.symbol(20, .semibold))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .rLit(V4Look.barRadius, halo: false)
    }
}
#endif


/// N39 (founder, 13B "talk only"): the session's controls are one start/stop button, and the mute sits inside the
/// "new journal" pill. `-DemoTalkButton today|A|B|C` (today: pause and stop, two buttons). A: a mic at the pill's
/// trailing end. B: the wave at the pill's leading end is the mute. C: the word "mute" in a small chip in the pill.
/// In the demo the mute holds the session the way pause did.
enum V4TalkButton: String {
    case today, mic = "A", wave = "B", word = "C"
    static let current = Self(rawValue: DemoPicks.string("DemoTalkButton") ?? "") ?? .today
}
