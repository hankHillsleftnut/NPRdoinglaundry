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

    private let live = DemoVoiceSession()
    private var preview: V4Preview?
    private var ticking: Task<Void, Never>?
    private var lastTick = Date()

    init(session: V4Session?) {
        self.session = session
    }

    var isRunning: Bool { pill != .ended }
    var minutes: Int { max(1, Int((elapsed / 60).rounded())) }

    // MARK: Start, pause, stop

    func start(_ way: V4.Way, preview wantsPreview: Bool = false) {
        guard !isRunning else { return }
        self.way = way
        turns = []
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
            live.mockScript = (session?.isNew == true && way == .read) ? V4.readyScript : nil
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
        if pill != .paused, pill != .connecting {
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
