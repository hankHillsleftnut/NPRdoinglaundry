//
//  V4Bar.swift
//  Retro Demo (DEBUG only): v4's bar (barV3, F649), one pair at the foot of the screen: a pill 217 wide, a 56 circle,
//  a 56 button, 8 apart, height 56.
//  On the grid and an earlier page: the pill is a field ("new journal", "add to this journal…"), the circle the pen, the
//  button lit (plus, or the mic). In a session: the pill shows the bars, the title and "retro · 0:19" or
//  "listening · 1:45", the circle pauses, the button stops (calm, no red). It glows behind the pill when he talks.
//  Also the key sheet: the demo's one setting, the OpenAI key, pasted once into the keychain.
//
#if DEBUG
import SwiftUI
import UIKit

struct V4SessionBar: View {
    let run: V4Run
    let title: String
    let stop: () -> Void

    var body: some View {
        HStack(spacing: V4Look.pair) {
            pill
                .background {
                    V4Glow(amount: run.pill == .listening ? 1 : 0, warm: Double(run.micLevel))
                        .padding(.horizontal, -30)
                        .padding(.vertical, -34)
                        .animation(.easeInOut(duration: 0.5), value: run.pill)
                }
            Button(action: run.togglePause) {
                V4Well {
                    Image(systemName: run.isPaused ? "play.fill" : "pause.fill").font(.system(size: 16))
                }
            }
            .buttonStyle(.plain)
            .rPress(haptic: RHaptic.press)
            .accessibilityLabel(run.isPaused ? "carry on" : "pause")
            Button(action: stop) {
                V4Well(ring: true) {
                    RoundedRectangle(cornerRadius: 3).frame(width: 14, height: 14)
                }
            }
            .buttonStyle(.plain)
            .rPress(haptic: RHaptic.press)
            .accessibilityLabel("end the session")
        }
        .frame(height: V4Look.barHeight)
    }

    private var pill: some View {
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
        .rRaised(28)
        .accessibilityElement(children: .combine)
    }

    private var sub: String {
        let clock = Duration.seconds(run.elapsed).formatted(.time(pattern: .minuteSecond))
        switch run.pill {
        case .connecting: return "connecting…"
        case .retro: return "retro · \(clock)"
        case .listening: return "listening · \(clock)"
        case .paused: return "paused"
        case .ended: return "saved · \(run.minutes) min"
        }
    }
}

/// The bar when nothing is running: the field, the pen, the lit button. The pen jots a line in place.
struct V4ComposeBar: View {
    let placeholder: String
    /// "plus" on the grid, "mic" on an earlier page.
    var lit = "plus"
    @Binding var jotting: Bool
    var saved: (title: String, minutes: Int)?
    let talk: () -> Void

    @State private var jot = ""
    @State private var added = false
    @FocusState private var focused: Bool

    init(placeholder: String, lit: String = "plus", jotting: Binding<Bool>, saved: (title: String, minutes: Int)? = nil, talk: @escaping () -> Void) {
        self.placeholder = placeholder
        self.lit = lit
        _jotting = jotting
        self.saved = saved
        self.talk = talk
    }

    var body: some View {
        HStack(spacing: V4Look.pair) {
            field
            Button {
                if jotting { finishJot() } else { jotting = true; focused = true }
            } label: {
                V4Well { Image(systemName: jotting ? "checkmark" : "pencil").font(.system(size: 17, weight: .medium)) }
            }
            .buttonStyle(.plain)
            .rPress(haptic: RHaptic.press)
            .accessibilityLabel(jotting ? "done" : "write")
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
    }

    @ViewBuilder private var field: some View {
        HStack(spacing: 10) {
            if let saved, !jotting {
                Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(V4Look.text)
                    .padding(.leading, 6)
                VStack(alignment: .leading, spacing: 1) {
                    Text(saved.title).font(.system(size: 15, weight: .medium)).foregroundStyle(V4Look.text).lineLimit(1)
                    Text("saved · \(saved.minutes) min").font(V4Look.geist(12)).foregroundStyle(V4Look.label)
                }
            } else if jotting {
                TextField("one line, for today", text: $jot)
                    .font(.system(size: 17))
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(finishJot)
            } else if added {
                Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(V4Look.text)
                Text("added to today").font(.system(size: 17)).foregroundStyle(V4Look.text)
            } else {
                Text(placeholder).font(.system(size: 17)).foregroundStyle(V4Look.label)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .rRaised(28)
        .contentShape(.capsule)
        .onTapGesture { if !jotting, saved == nil { talk() } }
        .animation(.easeInOut(duration: 0.25), value: saved?.title)
    }

    private func finishJot() {
        focused = false
        jotting = false
        guard !jot.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        jot = ""
        added = true
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            added = false
        }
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
