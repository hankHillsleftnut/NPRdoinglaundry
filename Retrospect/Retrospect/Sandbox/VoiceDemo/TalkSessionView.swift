//
//  TalkSessionView.swift
//  Retro Demo (DEBUG only): the live session, zoomed in from the talk card. A dark page with a breathing ink
//  orb that follows whoever is talking, live captions (Retro's words bright, hers softer), chips for the
//  memories Retro pulls, the engine in small type, and one button to end. Retro speaks first.
//
#if DEBUG
import SwiftUI
import UIKit

struct TalkSessionView: View {
    let session: DemoVoiceSession
    let close: () -> Void

    @State private var hasKey = DemoKeyStore.hasKey
    @State private var pasted = ""
    @State private var keyRefused = false

    private static let ink = Color(red: 0.055, green: 0.051, blue: 0.047)

    var body: some View {
        ZStack {
            Self.ink.ignoresSafeArea()
            RadialGradient(colors: [Color(red: 0.12, green: 0.30, blue: 0.45).opacity(0.55), .clear], center: .center, startRadius: 10, endRadius: 420)
                .ignoresSafeArea()
                .opacity(0.4 + Double(max(session.retroLevel, session.micLevel)) * 0.6)
                .animation(.easeOut(duration: 0.25), value: session.retroLevel)
            VStack(spacing: 0) {
                header
                Spacer(minLength: 0)
                if hasKey {
                    TalkOrb(level: CGFloat(max(session.retroLevel, session.micLevel * 0.7)), speaking: session.phase == .speaking)
                        .frame(width: 220, height: 220)
                    Text(status)
                        .rText(.metaLine)
                        .foregroundStyle(Color.white.opacity(0.6))
                        .padding(.top, RDimension.space4)
                        .contentTransition(.opacity)
                        .animation(.easeInOut(duration: 0.2), value: status)
                } else {
                    keyEntry
                }
                Spacer(minLength: 0)
                if hasKey {
                    memories
                    captions
                    controls
                }
            }
            .padding(.horizontal, RDimension.spaceScreenMargin)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if hasKey { session.start() }
        }
        .onDisappear { session.stop() }
        .statusBarHidden(false)
    }

    // MARK: Parts

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Circle().fill(session.isRunning ? Color(red: 1, green: 0.42, blue: 0.37) : Color.white.opacity(0.3))
                        .frame(width: 7, height: 7)
                    Text(session.isRunning ? "live with retro" : "retro")
                        .rText(.labelMedium)
                        .foregroundStyle(Color.white)
                }
                if let engine = session.engine {
                    Text(engineLine(engine))
                        .rText(.metaLine)
                        .foregroundStyle(Color.white.opacity(0.45))
                }
            }
            Spacer()
            Button {
                session.stop()
                close()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.8))
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.white.opacity(0.1)))
            }
            .accessibilityLabel("close")
        }
        .padding(.top, RDimension.space3)
    }

    private func engineLine(_ engine: DemoVoiceSession.Engine) -> String {
        var line = engine.label
        if let startedAt = session.startedAt, session.isRunning {
            line += " · " + Duration.seconds(Date().timeIntervalSince(startedAt)).formatted(.time(pattern: .minuteSecond))
        }
        return line
    }

    private var status: String {
        if let notice = session.notice { return notice }
        switch session.phase {
        case .idle, .connecting: return "connecting…"
        case .listening: return "listening"
        case .hearing: return "hearing you"
        case .speaking: return "retro is talking. you can cut in."
        case .ended: return "session ended"
        }
    }

    private var memories: some View {
        let shown = Array(session.memories.prefix(3))
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(shown) { fact in
                HStack(spacing: 6) {
                    Image(systemName: "sparkle")
                        .font(.system(size: 10, weight: .semibold))
                    Text(fact.chip)
                        .lineLimit(1)
                }
                .rText(.metaLine)
                .foregroundStyle(Color.white.opacity(0.75))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.white.opacity(0.08)))
                .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: shown.map(\.id))
        .padding(.bottom, RDimension.space3)
    }

    private var captions: some View {
        let recent = Array(session.lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }.suffix(2))
        return VStack(alignment: .leading, spacing: RDimension.space2) {
            ForEach(recent) { line in
                Text(line.text.trimmingCharacters(in: .whitespaces))
                    .font(.system(size: line.isRetro ? 20 : 17, weight: line.isRetro ? .regular : .regular, design: line.isRetro ? .serif : .default))
                    .foregroundStyle(Color.white.opacity(line.isRetro ? 0.95 : 0.55))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(5)
                    .transition(.opacity)
            }
        }
        .frame(minHeight: 150, alignment: .bottom)
        .animation(.easeOut(duration: 0.2), value: recent.map(\.id))
    }

    private var controls: some View {
        HStack {
            Spacer()
            if session.isRunning {
                Button {
                    session.stop()
                } label: {
                    Label("end", systemImage: "phone.down.fill")
                        .labelStyle(.iconOnly)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .frame(width: 68, height: 68)
                        .background(Circle().fill(Color(red: 0.94, green: 0.39, blue: 0.37)))
                }
                .accessibilityLabel("end the conversation")
            } else {
                Button {
                    session.start()
                } label: {
                    Text(session.phase == .ended ? "talk again" : "start")
                        .rText(.buttonLabel)
                        .foregroundStyle(Self.ink)
                        .padding(.horizontal, 28)
                        .frame(height: 52)
                        .background(Capsule().fill(Color.white))
                }
            }
            Spacer()
        }
        .padding(.vertical, RDimension.space6)
    }

    private var keyEntry: some View {
        VStack(alignment: .leading, spacing: RDimension.space3) {
            Text("one thing first")
                .rText(.inkTitle)
                .foregroundStyle(Color.white)
            Text("this demo talks to openai straight from your phone. paste an openai api key once; it stays in this app's keychain on this phone and nowhere else.")
                .rText(.textMd)
                .foregroundStyle(Color.white.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
            SecureField("sk-…", text: $pasted)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.08)))
                .foregroundStyle(Color.white)
            if keyRefused {
                Text("that doesn't look like an openai key (it starts with sk-).")
                    .rText(.metaLine)
                    .foregroundStyle(Color(red: 1, green: 0.6, blue: 0.55))
            }
            HStack(spacing: RDimension.space3) {
                Button("paste") {
                    pasted = UIPasteboard.general.string ?? pasted
                }
                .rText(.buttonLabel)
                .foregroundStyle(Color.white)
                .padding(.horizontal, 20)
                .frame(height: 48)
                .background(Capsule().fill(Color.white.opacity(0.12)))
                Button("save and start") {
                    if DemoKeyStore.save(pasted) {
                        pasted = ""
                        keyRefused = false
                        hasKey = true
                        session.start()
                    } else {
                        keyRefused = true
                    }
                }
                .rText(.buttonLabel)
                .foregroundStyle(Self.ink)
                .padding(.horizontal, 20)
                .frame(height: 48)
                .background(Capsule().fill(Color.white))
            }
        }
    }
}

/// The ink orb: three soft blobs in the brief's colours, breathing on their own and swelling with the voice.
struct TalkOrb: View {
    var level: CGFloat
    var speaking: Bool

    var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                let side = min(size.width, size.height)
                let centre = CGPoint(x: size.width / 2, y: size.height / 2)
                let swell = 1 + min(level, 1) * 0.35
                let colors: [Color] = [
                    Color(red: 0.498, green: 0.804, blue: 1),
                    Color(red: 0.122, green: 0.490, blue: 0.729),
                    Color(red: 1, green: 0.784, blue: 0.361),
                ]
                context.addFilter(.blur(radius: side * 0.08))
                for (index, color) in colors.enumerated() {
                    let phase = t * (speaking ? 1.6 : 0.7) + Double(index) * 2.1
                    let wobble = side * 0.06 * swell
                    let x = centre.x + CGFloat(cos(phase)) * wobble
                    let y = centre.y + CGFloat(sin(phase * 1.3)) * wobble
                    let radius = side * (index == 2 ? 0.2 : 0.3) * swell * (1 + 0.04 * CGFloat(sin(t * 2 + Double(index))))
                    let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                    context.fill(Path(ellipseIn: rect), with: .color(color.opacity(index == 2 ? 0.85 : 0.9)))
                }
            }
        }
        .animation(.easeOut(duration: 0.15), value: level)
        .accessibilityHidden(true)
    }
}
#endif
