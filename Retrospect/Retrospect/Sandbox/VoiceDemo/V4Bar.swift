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

struct V4SessionBar: View {
    let run: V4Run
    let title: String
    let stop: () -> Void

    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// T1 A: the pill widens over the pause slot (217 → 281) on the sheet spring.
    private var merge: Animation? { reduceMotion ? .easeInOut(duration: RNumber.motionDurationFast) : RMotion.sheet }

    var body: some View {
        HStack(spacing: V4Look.pair) {
            pill
                .background {
                    V4Glow(amount: run.pill == .listening && !run.typing && run.quietEndsAt == nil ? 1 : 0, warm: Double(run.micLevel))
                        .padding(.horizontal, -30)
                        .padding(.vertical, -34)
                        .animation(.easeInOut(duration: 0.5), value: run.pill)
                        .animation(.easeInOut(duration: 0.5), value: run.typing)
                        // S1 A: the glow falls in 140 ms when the quiet stop is coming
                        .animation(.easeOut(duration: RNumber.motionDurationFast), value: run.quietEndsAt == nil)
                }
            if !run.typing {
                Button(action: run.togglePause) {
                    V4Well {
                        Image(systemName: run.isPaused ? "play.fill" : "pause.fill").font(.system(size: 16))
                    }
                }
                .buttonStyle(.plain)
                .rPress(haptic: RHaptic.press)
                .accessibilityLabel(run.isPaused ? "carry on" : "pause")
                // the well folds into the widening pill: it shrinks and fades as the pill reaches over it
                .transition(.scale(scale: 0.6, anchor: .leading).combined(with: .opacity))
            }
            Button(action: stop) {
                V4Well(ring: true) {
                    RoundedRectangle(cornerRadius: 3).frame(width: 14, height: 14)
                }
                .overlay { V4QuietRing(endsAt: run.quietEndsAt) }
            }
            .buttonStyle(.plain)
            .rPress(haptic: RHaptic.press)
            .accessibilityLabel("end the session")
        }
        .frame(height: V4Look.barHeight)
        .animation(merge, value: run.typing)
        // keyboard down by any cause (a scroll, tapping out, the mic): back to voice
        .onChange(of: focused) { _, now in
            if !now { run.endTyping() }
        }
        .onChange(of: run.typing) { _, now in
            if !now { focused = false }
        }
    }

    private var pill: some View {
        ZStack(alignment: .leading) {
            voice
                // the voice words and bars leave in 140 ms; the field comes in 50 ms later, never both at full
                .opacity(run.typing ? 0 : 1)
                .animation(.easeOut(duration: RNumber.motionDurationFast), value: run.typing)
                .allowsHitTesting(!run.typing)
            field
                .opacity(run.typing ? 1 : 0)
                .animation(.easeOut(duration: RNumber.motionDurationFast).delay(run.typing ? 0.05 : 0), value: run.typing)
                .allowsHitTesting(run.typing)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .rRaised(28)
    }

    /// The pill while voice runs. A tap turns it into the field.
    private var voice: some View {
        Button {
            run.beginTyping()
            focused = true
        } label: {
            HStack(spacing: 0) {
                V4Bars(level: run.pill == .listening ? max(run.micLevel, 0.08) : run.pill == .retro ? max(run.retroLevel, 0.1) : 0,
                       color: run.pill == .listening ? V4Look.accent : run.pill == .retro ? V4Look.text : V4Look.waveIdle)
                    .frame(width: 24)
                    .padding(.leading, 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(V4Look.text)
                        .lineLimit(1)
                    Text(sub)
                        .font(V4Look.geist(12))
                        .foregroundStyle(V4Look.label)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .padding(.leading, 16)
                Spacer(minLength: 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .rPress(haptic: RHaptic.press)
        .accessibilityElement(children: .combine)
        .accessibilityHint("type into the session")
    }

    /// The pill as the field: what he types, and at its end the mic (back to voice) or, with words in it, send.
    private var field: some View {
        HStack(spacing: V4Look.pair) {
            TextField("add to this journal…", text: Binding(get: { run.draft }, set: { run.draft = $0 }))
                .font(.system(size: 17))
                .foregroundStyle(V4Look.text)
                .focused($focused)
                .submitLabel(.send)
                .onSubmit(send)
                .padding(.leading, 18)
            Button {
                if hasWords { send() } else { focused = false }
            } label: {
                Image(systemName: hasWords ? "arrow.up" : "mic.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(hasWords ? .white : V4Look.text)
                    .frame(width: 40, height: 40)
                    .background(hasWords ? V4Look.accent : V4Look.underlay, in: .circle)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .rPress(haptic: RHaptic.press)
            .padding(.trailing, 8)
            .accessibilityLabel(hasWords ? "send" : "back to voice")
            .animation(.spring(response: 0.3, dampingFraction: 0.9), value: hasWords)
        }
    }

    private var hasWords: Bool { !run.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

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
        case .listening: return run.quietEndsAt != nil ? "quiet · \(clock)" : "\(kept)listening · \(clock)"
        case .paused: return drafted ? "draft kept · paused" : "paused"
        case .ended: return "saved · \(run.minutes) min"
        }
    }
}

/// S1 A: the stop button's ring fills over the last 3 s before a quiet stop; when full, the session ends as stop does.
struct V4QuietRing: View {
    let endsAt: Date?

    var body: some View {
        if let endsAt {
            TimelineView(.animation) { context in
                let left = endsAt.timeIntervalSince(context.date)
                let filled = min(max(1 - left / DemoVoiceSession.quietWarning, 0), 1)
                Circle()
                    .trim(from: 0, to: filled)
                    .stroke(V4Look.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(-1.5)
            }
            .transition(.opacity.animation(.easeOut(duration: RNumber.motionDurationFast)))
            .allowsHitTesting(false)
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

    @State private var jot = ""
    @FocusState private var focused: Bool

    init(placeholder: String, lit: String = "plus", jotting: Binding<Bool>, saved: (title: String, minutes: Int)? = nil,
         writes: ((String) -> Void)? = nil, talk: @escaping () -> Void) {
        self.placeholder = placeholder
        self.lit = lit
        _jotting = jotting
        self.saved = saved
        self.writes = writes
        self.talk = talk
    }

    var body: some View {
        HStack(spacing: V4Look.pair) {
            field
            Button(action: talk) {
                Image(systemName: lit == "plus" ? "plus" : "mic.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 56, height: 56)
                    .rLit(28)
            }
            .buttonStyle(.plain)
            .rPress(haptic: RHaptic.press)
            .accessibilityLabel(lit == "plus" ? "new journal, by voice" : "talk")
        }
        .frame(height: V4Look.barHeight)
        .onChange(of: focused) { _, now in jotting = now }
    }

    @ViewBuilder private var field: some View {
        HStack(spacing: V4Look.pair) {
            if let saved, writes == nil {
                Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(V4Look.text)
                    .padding(.leading, 6)
                VStack(alignment: .leading, spacing: 1) {
                    Text(saved.title).font(.system(size: 15, weight: .medium)).foregroundStyle(V4Look.text).lineLimit(1)
                    Text("saved · \(saved.minutes) min").font(V4Look.geist(12)).foregroundStyle(V4Look.label)
                }
                Spacer(minLength: 0)
            } else if writes != nil {
                TextField(placeholder, text: $jot)
                    .font(.system(size: 17))
                    .foregroundStyle(V4Look.text)
                    .focused($focused)
                    .submitLabel(.send)
                    .onSubmit(send)
                if hasWords {
                    Button(action: send) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(V4Look.accent, in: .circle)
                    }
                    .buttonStyle(.plain)
                    .rPress(haptic: RHaptic.press)
                    .accessibilityLabel("send")
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            } else {
                Text(placeholder).font(.system(size: 17)).foregroundStyle(V4Look.label)
                Spacer(minLength: 0)
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, hasWords ? 8 : 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .rRaised(28)
        .contentShape(.capsule)
        .onTapGesture {
            if writes != nil {
                focused = true
            } else if saved == nil {
                talk()
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.9), value: hasWords)
        .animation(.easeInOut(duration: 0.25), value: saved?.title)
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
                .font(.system(size: 15))
                .foregroundStyle(V4Look.label)
                .fixedSize(horizontal: false, vertical: true)
            SecureField("sk-…", text: $pasted)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(size: 17))
                .padding(.horizontal, 16)
                .frame(height: 48)
                .rRaised(24)
            if refused {
                Text("that doesn’t look like an openai key (it starts with sk-).")
                    .font(V4Look.geist(12))
                    .foregroundStyle(RColor.textSecondary)
            }
            HStack(spacing: V4Look.pair) {
                Button("paste") { pasted = UIPasteboard.general.string ?? pasted }
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(V4Look.text)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .rRaised(24)
                Button("save and start") {
                    if DemoKeyStore.save(pasted.trimmingCharacters(in: .whitespacesAndNewlines)) {
                        pasted = ""
                        done(false)
                    } else {
                        refused = true
                    }
                }
                .font(.system(size: 17, weight: .semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .rLit(24)
            }
            .buttonStyle(.plain)
            Button("no key yet: preview it in the phone’s voice") { done(true) }
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(V4Look.accent)
                .frame(maxWidth: .infinity)
                .padding(.top, V4Look.inside)
        }
        .padding(V4Look.gutter)
        .presentationBackground(V4Look.canvas)
    }
}
#endif
