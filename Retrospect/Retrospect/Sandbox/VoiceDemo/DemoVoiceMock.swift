//
//  DemoVoiceMock.swift
//  Retro Demo (DEBUG only): a scripted, silent stand-in for GPT-Live, for filming the session page without a key.
//
//  Chosen only by the launch argument `-DemoVoiceMock`, never by a screen or a setting. It drives the same
//  DemoVoiceSession state the live engine does (phase, lines, reading, readFraction, levels, isPaused), so V4Run
//  and the page run unchanged. Nothing is played: no audio engine, no microphone, no speech synthesis. The levels
//  are made up so the orb moves. Real latency and the real event stream are not modelled.
//
#if DEBUG
import Foundation

@MainActor
final class DemoVoiceMock {
    static var isOn: Bool { ProcessInfo.processInfo.arguments.contains("-DemoVoiceMock") }
    /// S4 A, filming only: in a new journal he talks (V4.freshScript) instead of the page staying quiet.
    static var freshSpeech: Bool { ProcessInfo.processInfo.arguments.contains("-DemoFreshSpeech") }

    /// Characters per second of Retro's (silent) voice, about a calm reading pace.
    static let charsPerSecond = 14.0

    private weak var session: DemoVoiceSession?
    private let brief: DemoVoiceSession.Brief
    private let script: [V4.ScriptTurn]?
    private let timeScale: Double
    private var task: Task<Void, Never>?
    /// What happened, in order: for the test and for the notes.
    private(set) var events: [String] = []
    var onFinish: (() -> Void)?

    init(session: DemoVoiceSession, brief: DemoVoiceSession.Brief, script: [V4.ScriptTurn]?, timeScale: Double = 1) {
        self.session = session
        self.brief = brief
        self.script = script
        self.timeScale = timeScale
    }

    func start() {
        task = Task { [weak self] in
            await self?.play()
            self?.onFinish?()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }

    private func log(_ event: String) { events.append(event) }

    // MARK: The timeline

    private func play() async {
        guard let session else { return }
        log("connecting")
        session.phase = .connecting
        session.engine = .mock
        await wait(0.9)
        guard !Task.isCancelled else { return }
        session.startedAt = Date()
        session.phase = .listening
        log("started")

        if let text = brief.readText {
            log("read.begin")
            session.reading = true
            session.readFraction = 0
            let length = Double(text.count) / Self.charsPerSecond
            await speak(for: length) { progress in session.readFraction = progress }
            session.phase = .listening
            await wait(0.8) // the live engine ends the reading after 0.8 s of quiet
            session.readFraction = 1
            session.reading = false
            log("read.end")
        }

        let turns = script ?? [V4.ScriptTurn(isRetro: true, paragraphs: [brief.readText == nil ? "What’s on your mind today?" : "That’s the page. What stands out?"], seconds: 0)]
        for (index, turn) in turns.enumerated() {
            guard !Task.isCancelled else { return }
            if turn.isRetro {
                await wait(Double.random(in: 0.3 ... 0.8))
                await retroSays(turn.paragraphs.joined(separator: " "), index: index)
            } else {
                await wait(0.6)
                await heSays(turn.paragraphs.joined(separator: " "), index: index)
            }
        }
        guard !Task.isCancelled else { return }
        log("script.end")
        // the quiet clock, as the live engine keeps it: the last 3 s are shown, and a touch starts it again (S1 A)
        let limit = DemoVoiceSession.quietLimit
        var quiet = 0.0
        var kept = session.kept
        while quiet < limit {
            guard !Task.isCancelled else { return }
            if session.kept != kept {
                kept = session.kept
                quiet = 0
            }
            session.settled = quiet >= DemoVoiceSession.settleAfter
            if quiet >= limit - DemoVoiceSession.quietWarning {
                if session.quietEndsAt == nil { session.quietEndsAt = Date().addingTimeInterval((limit - quiet) * timeScale) }
            } else {
                session.quietEndsAt = nil
            }
            await wait(0.25)
            quiet += 0.25
        }
        guard !Task.isCancelled else { return }
        log("quiet.stop")
        session.quietEndsAt = nil
        session.endedQuiet = true
        session.stop()
        session.notice = "stopped after a quiet stretch, to save the session."
    }

    /// His words arrive as transcript deltas, a word every 80–150 ms, as GPT-Live's input transcript does.
    private func heSays(_ text: String, index: Int) async {
        guard let session else { return }
        log("him.\(index)")
        let words = text.split(separator: " ")
        session.lines.append(DemoVoiceSession.Line(isRetro: false, text: ""))
        let line = session.lines.count - 1
        for word in words {
            guard !Task.isCancelled else { return }
            session.phase = .hearing
            session.micLevel = session.isPaused ? 0 : Float.random(in: 0.35 ... 0.8)
            session.lines[line].text += (session.lines[line].text.isEmpty ? "" : " ") + word
            await wait(Double.random(in: 0.08 ... 0.15))
        }
        session.micLevel = 0
        await wait(1.2) // the live engine shows "hearing" for 1.2 s after his last word
        session.phase = .listening
    }

    /// Retro's transcript runs ahead of its audio; the (silent) audio sets how long it "speaks".
    private func retroSays(_ text: String, index: Int) async {
        guard let session else { return }
        log("retro.\(index)")
        session.lines.append(DemoVoiceSession.Line(isRetro: true, text: ""))
        let line = session.lines.count - 1
        session.phase = .speaking
        let words = text.split(separator: " ")
        let wordsFirst = Task { @MainActor [weak session] in
            for word in words {
                guard let session, !Task.isCancelled else { return }
                session.lines[line].text += (session.lines[line].text.isEmpty ? "" : " ") + word
                try? await Task.sleep(for: .seconds(0.04 * self.timeScale))
            }
        }
        await speak(for: Double(text.count) / Self.charsPerSecond) { _ in }
        _ = await wordsFirst.value
        session.phase = .listening
    }

    /// "Plays" for a while: Retro's level moves, nothing is heard. Holds while paused.
    private func speak(for seconds: Double, progress: (Double) -> Void) async {
        guard let session else { return }
        session.phase = .speaking
        var played = 0.0
        var swing = 0.0
        while played < seconds, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(0.05 * timeScale))
            if session.isPaused {
                session.retroLevel = 0
                continue
            }
            played += 0.05
            swing += 0.33
            session.retroLevel = Float(0.45 + 0.25 * abs(sin(swing)))
            progress(min(1, played / max(seconds, 0.01)))
        }
        session.retroLevel = 0
    }

    /// Waits, not counting time paused.
    private func wait(_ seconds: Double) async {
        var left = seconds
        while left > 0, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(0.05 * timeScale))
            if session?.isPaused != true { left -= 0.05 }
        }
    }
}
#endif
