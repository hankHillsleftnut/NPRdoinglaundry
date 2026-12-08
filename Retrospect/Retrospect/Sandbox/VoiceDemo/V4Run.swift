//
//  V4Run.swift
//  Retro Demo (DEBUG only): one session on its page, as the page sees it: the sentence being read, the turns
//  after the article (his words, Retro's paragraphs, the print between them), and what the bar says.
//  Two engines feed it: the live one (GPT-Live, Realtime fallback: DemoVoiceSession) with the pasted key, and a
//  preview without a key that plays the designed session (V4.readyScript) in the phone's own voice.
//
#if DEBUG
import AVFoundation
import Observation
import SwiftUI

@MainActor @Observable
final class V4Run {
    enum Pill: Equatable { case connecting, retro, listening, paused, ended }

    struct Turn: Identifiable, Equatable {
        let id: String
        let isRetro: Bool
        var paragraphs: [String]
        var show: V4Show?
        var showShown = false
        var began: Date
        /// Typed into the bar (his line) or written back (Retro's answer, in bursts that land wet): T1 A.
        var written = false
    }

    let session: V4Session?
    private(set) var way: V4.Way?
    private(set) var isPreview = false
    private(set) var reading = false
    /// The sentence of the page being read aloud (V4Session.readSentences).
    private(set) var readIndex: Int?
    private(set) var turns: [Turn] = []
    private(set) var pill: Pill = .ended
    private(set) var retroLevel: Float = 0
    private(set) var micLevel: Float = 0
    private(set) var elapsed: TimeInterval = 0
    private(set) var notice: String?
    private(set) var engineLabel: String?
    /// T1 A: the keyboard is up in the bar. Retro holds (its voice paused) until he goes back to voice.
    private(set) var typing = false
    /// What he has typed and not sent. Kept when the keyboard goes down ("draft kept · listening").
    var draft = ""
    /// S4 A: a touch on the blank page asks the bar to put the caret there (the bar owns the field's focus).
    var focusRequests = 0

    private let live = DemoVoiceSession()
    private var preview: V4Preview?
    private var ticking: Task<Void, Never>?
    private var lastTick = Date()
    /// Typing paused the voice, so going back to voice resumes it (a pause he made himself stays).
    private var heldForTyping = false
    /// His typed lines and Retro's written answers. The live engine rebuilds `turns` from its own lines on every
    /// tick, so these are kept apart and merged in by time.
    private(set) var written: [Turn] = []
    private var writing: Task<Void, Never>?
    /// Answers sent for and not yet fully written, oldest first (B6: a second send waits its turn, nothing is lost).
    private var owed: [(id: String, reply: String)] = []

    /// `kept`: lines he typed into this earlier session before, with Retro's answers (C1: "added to this journal"
    /// keeps its promise when the page is opened again).
    init(session: V4Session?, kept: [Turn] = []) {
        self.session = session
        written = kept
        turns = kept
    }

    var isRunning: Bool { pill != .ended }
    var minutes: Int { max(1, Int((elapsed / 60).rounded())) }

    // MARK: Ending (S1 A)

    /// Inside the last 3 s before a quiet stop: when it stops. The stop button's ring fills toward it.
    var quietEndsAt: Date? { isRunning && !isPreview && !isPaused ? live.quietEndsAt : nil }
    /// The session stopped itself after a quiet stretch; the page ends it the way stop does.
    var endedQuiet: Bool { live.endedQuiet }
    /// S3 A: quiet for a while, so the bar has settled ("still here", the glow an ember). Paused is its own state.
    var settled: Bool { isRunning && !isPreview && !isPaused && pill == .listening && live.settled }
    /// A touch on the page keeps a quiet session going.
    func keepGoing() { live.keepGoing() }
    /// S4 A: the id his next typed line will have, so the words on the page and the bubble they become are one row.
    var nextTypedID: String { "typed-\(written.filter { !$0.isRetro }.count)" }

    /// Something of his is in it (any word, spoken or typed): only then is the session saved (S1 D5).
    var heSaidSomething: Bool {
        turns.contains { !$0.isRetro && !$0.paragraphs.joined().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    // MARK: Start, pause, stop

    func start(_ way: V4.Way, preview wantsPreview: Bool = false) {
        guard !isRunning else { return }
        self.way = way
        // what he wrote on the saved page stays in the thread when a session starts on it
        turns = written
        readIndex = nil
        elapsed = 0
        notice = nil
        pill = .connecting
        isPreview = wantsPreview
        if wantsPreview {
            let preview = V4Preview(run: self)
            self.preview = preview
            engineLabel = "preview · the phone’s voice"
            preview.play(session: session, way: way)
        } else {
            // S4 A: a new journal says nothing first; only the filming script has him talk into it
            live.mockScript = (session?.isNew == true && way == .read) ? V4.readyScript
                : way == .fresh ? (DemoVoiceMock.freshSpeech ? V4.freshScript : []) : nil
            live.start(V4.brief(session, way))
            engineLabel = nil
        }
        lastTick = Date()
        ticking?.cancel()
        ticking = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    func togglePause() {
        live.keepGoing()
        if isPreview {
            preview?.togglePause()
        } else if live.isPaused {
            live.resume()
        } else {
            live.pause()
        }
        tick()
    }

    var isPaused: Bool { isPreview ? (preview?.isPaused ?? false) : live.isPaused }

    func stop() {
        typing = false
        heldForTyping = false
        keepDraft()
        settleWriting()
        guard isRunning || ticking != nil else { return }
        preview?.stop()
        preview = nil
        live.stop()
        ticking?.cancel()
        ticking = nil
        reading = false
        readIndex = nil
        retroLevel = 0
        micLevel = 0
        pill = .ended
    }

    // MARK: Typing in the session (T1 A: the pill becomes the field)

    /// Keyboard up: Retro holds. Called when the pill turns into the field.
    func beginTyping() {
        guard !typing else { return }
        fold { typing = true }
        if isRunning, !isPaused {
            heldForTyping = true
            togglePause()
        }
    }

    /// Keyboard down (the mic, tapping out, a scroll, Return on an empty field): back to voice, Retro listens.
    /// N23 `scoped`: the fold (pill widens, pause folds in) runs in its own transaction; the keyboard brings its own.
    private func fold(_ change: () -> Void) {
        if V4BarMove.current != .today, !UIAccessibility.isReduceMotionEnabled {
            withAnimation(RMotion.sheet, change)
        } else {
            change()
        }
    }

    func endTyping() {
        guard typing else { return }
        fold { typing = false }
        if heldForTyping, isRunning, isPaused { togglePause() }
        heldForTyping = false
    }

    /// His typed line goes into the thread as the same bubble his spoken words use; Retro writes back 0.6 s later.
    func send(_ text: String) {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }
        let count = written.filter { !$0.isRetro }.count
        append(Turn(id: "typed-\(count)", isRetro: false, paragraphs: [line], began: Date(), written: true))
        let reply = Self.writtenReply(count, live: isRunning, fresh: session == nil)
        let id = "written-\(count)"
        owed.append((id, reply))
        // B6: answers queue behind each other; a second send never cuts the first one off
        let previous = writing
        writing = Task { [weak self] in
            await previous?.value
            try? await Task.sleep(for: .seconds(Self.answerDelay))
            guard let self, !Task.isCancelled else { return }
            self.append(Turn(id: id, isRetro: true, paragraphs: [""], began: Date(), written: true))
            for burst in Self.bursts(reply) {
                guard !Task.isCancelled else { return }
                self.rewrite(id, burst)
                try? await Task.sleep(for: .milliseconds(Self.burstStep))
            }
            self.owed.removeAll { $0.id == id }
        }
    }

    /// S4 A (T1's open gap): words still on the page when he stops are his, so they are kept as his last line, with
    /// no answer owed; the tile's line and the saved thread both have them.
    /// Also called as a throw or the quiet stop starts home, so unsent typed words are saved with the session (TOGETHER 1).
    func keepDraft() {
        let line = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = ""
        guard !line.isEmpty else { return }
        let count = written.filter { !$0.isRetro }.count
        append(Turn(id: "typed-\(count)", isRetro: false, paragraphs: [line], began: Date(), written: true))
    }

    /// Stop: whatever Retro still owes is written out whole at once, so the saved thread has every answer.
    private func settleWriting() {
        writing?.cancel()
        writing = nil
        for (id, reply) in owed {
            if written.contains(where: { $0.id == id }) {
                rewrite(id, reply)
            } else {
                append(Turn(id: id, isRetro: true, paragraphs: [reply], began: Date(), written: true))
            }
        }
        owed = []
    }

    /// 76 / N24 and journal A / N24: Retro still owes words of this written answer. In the container the wash stays
    /// behind it until its last burst; in a new journal a later answer waits for it before it arrives in the thread.
    func isWriting(_ id: String) -> Bool { owed.contains { $0.id == id } }

    /// T1 standard 13: Retro answers 0.6 s after the line lands (designed; the mock's gap is 0.3–0.8 s).
    static let answerDelay = 0.6
    /// T1 standard 12: three words a burst, one burst every 120 ms (designed).
    static let burstWords = 3
    static let burstStep = 120

    /// The answer as it grows: three more words each burst.
    static func bursts(_ text: String) -> [String] {
        let words = text.split(separator: " ").map(String.init)
        return stride(from: burstWords, through: words.count + burstWords - 1, by: burstWords).map {
            words.prefix(min($0, words.count)).joined(separator: " ")
        }
    }

    /// The demo has no text path to the live engine yet: Retro's written answers are designed lines.
    static func writtenReply(_ index: Int, live: Bool, fresh: Bool = false) -> String {
        // S4 A: in a blank journal Retro answers what he wrote, not an article
        let replies = fresh ? [
            "Kept, in your words. What made today the day you did it?",
            "That's on the page now. Keep writing, or say the next part out loud.",
            "Noted. I'll hold onto that for tonight's read.",
        ] : live ? [
            "Kept, in your words. Shorter how: less of it, or did it go by faster?",
            "That's on the page now. Say the next part out loud when you're ready, or keep writing.",
            "Noted. I'll hold onto that for tonight's read.",
        ] : [
            "Added to this journal. I'll read it back with the rest tonight.",
            "Kept. That sits under today's walk now.",
        ]
        return replies[index % replies.count]
    }

    /// The engine's turns and the written ones, in the order they began. Equal times keep the engine's first.
    static func merged(_ engine: [Turn], _ written: [Turn]) -> [Turn] {
        guard !written.isEmpty else { return engine }
        return (engine.enumerated().map { ($0.element, 0, $0.offset) } + written.enumerated().map { ($0.element, 1, $0.offset) })
            .sorted { ($0.0.began, $0.1, $0.2) < ($1.0.began, $1.1, $1.2) }
            .map(\.0)
    }

    private func append(_ turn: Turn) {
        written.append(turn)
        turns.append(turn)
    }

    private func rewrite(_ id: String, _ text: String) {
        if let index = written.firstIndex(where: { $0.id == id }) { written[index].paragraphs = [text] }
        if let index = turns.firstIndex(where: { $0.id == id }) { turns[index].paragraphs = [text] }
    }

    // MARK: Fed by the preview

    func previewReading(_ on: Bool, index: Int?) {
        reading = on
        readIndex = index
    }

    func previewTurn(_ turn: Turn) {
        turns.append(turn)
    }

    func previewWords(_ text: String, turn id: String) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        turns[index].paragraphs = [text]
    }

    // MARK: The clock

    private func tick() {
        let now = Date()
        // N31 / N39: under the one-button versions the clock keeps counting while muted and while he writes
        if pill != .paused || V4TalkButton.current != .today, pill != .connecting {
            elapsed += now.timeIntervalSince(lastTick)
        }
        lastTick = now
        if isPreview, let preview {
            pill = preview.isPaused ? .paused : preview.pill
            retroLevel = preview.retroLevel
            micLevel = preview.micLevel
        } else {
            followLive()
        }
        for index in turns.indices where turns[index].show != nil && !turns[index].showShown {
            if now.timeIntervalSince(turns[index].began) >= 0.7 { turns[index].showShown = true }
        }
    }

    private func followLive() {
        notice = live.notice
        if let engine = live.engine, live.isRunning {
            engineLabel = engine.label
        }
        retroLevel = live.retroLevel
        micLevel = live.micLevel
        reading = live.reading
        readIndex = reading ? Self.sentence(at: live.readFraction, in: session?.readSentences ?? []) : nil
        if live.isPaused {
            pill = .paused
        } else {
            switch live.phase {
            case .idle, .connecting: pill = .connecting
            case .speaking: pill = .retro
            case .hearing, .listening: pill = reading ? .retro : .listening
            case .ended: pill = .ended
            }
        }
        if live.phase == .ended {
            ticking?.cancel()
            ticking = nil
        }
        // the turns after the article: his words, and Retro's reply in paragraphs with one print between them
        var next: [Turn] = []
        var replies = 0
        for line in live.lines where !line.text.trimmingCharacters(in: .whitespaces).isEmpty {
            let id = line.id.uuidString
            let old = turns.first { $0.id == id }
            if line.isRetro {
                let show = (session?.isNew == true && way == .read && replies < V4.shows.count) ? V4.shows[replies] : nil
                replies += 1
                next.append(Turn(id: id, isRetro: true, paragraphs: Self.paragraphs(line.text), show: show, showShown: old?.showShown ?? false, began: line.began))
            } else {
                next.append(Turn(id: id, isRetro: false, paragraphs: [line.text.trimmingCharacters(in: .whitespaces)], began: line.began))
            }
        }
        next = Self.merged(next, written)
        if next != turns { turns = next }
    }

    /// Retro speaks essay prose: a reply of three or more sentences is two paragraphs.
    static func paragraphs(_ text: String) -> [String] {
        let sentences = V4.sentences(text.trimmingCharacters(in: .whitespacesAndNewlines))
        guard sentences.count >= 3 else { return [sentences.joined(separator: " ")] }
        let cut = (sentences.count + 1) / 2
        return [sentences[..<cut].joined(separator: " "), sentences[cut...].joined(separator: " ")]
    }

    /// The sentence a share of the article falls in, by characters.
    static func sentence(at fraction: Double, in sentences: [String]) -> Int? {
        guard !sentences.isEmpty else { return nil }
        let total = Double(sentences.reduce(0) { $0 + $1.count + 1 })
        var running = 0.0
        for (index, sentence) in sentences.enumerated() {
            running += Double(sentence.count + 1)
            if fraction * total < running { return index }
        }
        return sentences.count - 1
    }
}

// MARK: - The preview, without a key

/// Plays the session as designed, in the phone's own voice: the page read aloud (the wash follows the voice word by
/// word), then for the ready session the designed conversation, his words appearing as he would say them.
@MainActor
final class V4Preview: NSObject, AVSpeechSynthesizerDelegate {
    private weak var run: V4Run?
    private let synth = AVSpeechSynthesizer()
    private var task: Task<Void, Never>?
    private var finished: CheckedContinuation<Void, Never>?
    private var bounds: [Int] = []
    private var speaking = false
    private(set) var isPaused = false
    private(set) var pill: V4Run.Pill = .connecting
    private(set) var micLevel: Float = 0
    private var phase = 0.0

    init(run: V4Run) {
        self.run = run
        super.init()
        synth.delegate = self
    }

    var retroLevel: Float {
        guard speaking, !isPaused else { return 0 }
        phase += 0.33
        return Float(0.45 + 0.25 * abs(sin(phase)) + 0.1 * sin(phase * 2.3))
    }

    func play(session: V4Session?, way: V4.Way) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        task = Task { [weak self] in
            guard let self else { return }
            if let session, way == .read {
                pill = .retro
                let sentences = session.readSentences
                var offset = 0
                bounds = sentences.map { offset += $0.count + 1; return offset }
                run?.previewReading(true, index: 0)
                await say(sentences.joined(separator: " "), follows: true)
                run?.previewReading(false, index: nil)
                if session.isNew {
                    await playScript()
                }
            } else if way == .fresh {
                // S4 A: the blank journal waits for him
                pill = .listening
                return
            } else {
                await wait(0.6)
                let line = way == .fresh
                    ? "What’s on your mind today?"
                    : "This part needs the OpenAI key. Paste it, and I’ll carry on from here with you."
                let id = "p0"
                run?.previewTurn(V4Run.Turn(id: id, isRetro: true, paragraphs: [line], began: Date()))
                pill = .retro
                await say(line, follows: false)
            }
            pill = .listening
        }
    }

    private func playScript() async {
        for (index, turn) in V4.readyScript.enumerated() {
            guard !Task.isCancelled else { return }
            await wait(turn.isRetro ? 0.45 : 0.55)
            let id = "s\(index)"
            if turn.isRetro {
                pill = .retro
                run?.previewTurn(V4Run.Turn(id: id, isRetro: true, paragraphs: turn.paragraphs, show: turn.show.map { V4.shows[$0] }, began: Date()))
                await say(turn.paragraphs.joined(separator: " "), follows: false)
            } else {
                pill = .listening
                run?.previewTurn(V4Run.Turn(id: id, isRetro: false, paragraphs: [""], began: Date()))
                let words = turn.paragraphs[0].split(separator: " ")
                let step = turn.seconds / Double(max(words.count, 1))
                for count in 1 ... words.count {
                    micLevel = Float.random(in: 0.35 ... 0.8)
                    run?.previewWords(words.prefix(count).joined(separator: " "), turn: id)
                    await wait(step)
                }
                micLevel = 0
            }
        }
    }

    /// Waits, not counting time paused.
    private func wait(_ seconds: Double) async {
        var left = seconds
        while left > 0, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
            if !isPaused { left -= 0.05 }
        }
    }

    private func say(_ text: String, follows: Bool) async {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.96
        utterance.preUtteranceDelay = 0.05
        follow = follows
        speaking = true
        await withCheckedContinuation { continuation in
            finished = continuation
            synth.speak(utterance)
        }
        speaking = false
    }

    private var follow = false

    func togglePause() {
        isPaused.toggle()
        if isPaused {
            synth.pauseSpeaking(at: .word)
        } else {
            synth.continueSpeaking()
        }
    }

    func stop() {
        task?.cancel()
        synth.stopSpeaking(at: .immediate)
        finished?.resume()
        finished = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    private static var voice: AVSpeechSynthesisVoice? {
        let english = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") }
        return english.max { lhs, rhs in
            if lhs.quality != rhs.quality { return lhs.quality.rawValue < rhs.quality.rawValue }
            return (lhs.language == "en-GB" ? 1 : 0) < (rhs.language == "en-GB" ? 1 : 0)
        } ?? AVSpeechSynthesisVoice(language: "en-GB")
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        let location = characterRange.location
        Task { @MainActor in
            guard self.follow else { return }
            let index = self.bounds.firstIndex { location < $0 } ?? max(0, self.bounds.count - 1)
            self.run?.previewReading(true, index: index)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.finished?.resume()
            self.finished = nil
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.finished?.resume()
            self.finished = nil
        }
    }
}
#endif
