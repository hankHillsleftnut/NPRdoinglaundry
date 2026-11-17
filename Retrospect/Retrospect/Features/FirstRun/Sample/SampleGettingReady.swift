//
//  SampleGettingReady.swift
//  GR.ready: ON-10 on sample data. A silent stand-in for the recogniser: after a breath it "hears"
//  an invented answer one word at a time (each word pending until the next arrives), then the
//  utterance ends and goes in. Nothing is recorded, nothing leaves the phone, nothing is logged.
//
import Foundation
import Observation

#if DEBUG
/// The launcher's ON-10 states (`-Screen first-run -State getting-ready|getting-ready-still`).
enum GettingReadyScenario: String, CaseIterable {
    /// Live: words arrive, the answer goes in, the episode is made about 30 s later.
    case gettingReady = "getting-ready"
    /// Paper's frame (26LG-0), held: "thursday" still being heard, the line at 55%, never made.
    case gettingReadyStill = "getting-ready-still"
    /// Change 48, a slow read (founder's pick A): no line yet, the dot writes and the field asks. There is no
    /// "nothing connected" state: connecting is required before getting ready (F263).
    case slowRead = "getting-ready-slow-read"

    /// The episode's sample for this state.
    var episode: Flows.FirstEpisodeScenario {
        switch self {
        case .gettingReady: .makingThenReady
        case .gettingReadyStill, .slowRead: .making
        }
    }

    /// The sample read's lines for this state (DEBUG only: production lines come from the brain's first read).
    var dreamLines: [String] {
        switch self {
        case .gettingReady, .gettingReadyStill: SampleDreaming.readLines
        case .slowRead: []
        }
    }

    /// Whether the utterance ends (and goes in) or stays on its last word.
    var utteranceEnds: Bool {
        self == .gettingReady
    }
}

/// The read, on sample data (DEBUG only): two more lines each time the page asks (a brain round's two), in the shapes the brain's
/// code writes (src/onboarding/dreaming.ts; no title lines since review D1). Production never uses it: there the lines come from the brain.
@MainActor
@Observable
final class SampleDreaming: Flows.Dreaming {
    static let readLines = [
        "reading your calendar…",
        "reading tuesday's calendar… a lot of one-on-ones.",
        "thursday is the fullest day. 5 things on it.",
        "most of it happens before noon.",
        "reading your mail…",
        "one thread keeps going. 9 messages so far.",
    ]

    private(set) var state = Flows.DreamingState()
    private let lines: [String]

    init(lines: [String] = SampleDreaming.readLines) {
        self.lines = lines
    }

    func refresh() async {
        var next = state
        next.hasAnswered = true
        next.hasSources = !lines.isEmpty
        // two a time, as a brain round gives them (2 lines a round)
        for _ in 0 ..< 2 where next.lines.count < lines.count {
            let index = next.lines.count
            next.lines.append(Flows.DreamLine(id: "sample-\(index)", text: lines[index]))
        }
        next.reading = next.lines.count < lines.count
        state = next
    }
}

/// Plays one invented utterance per page, word by word, on the injected clock. A second `listen()`
/// (back to talking after typing) hears nothing more: the sample has said its piece.
/// F320: it has said its piece only once a word has been heard. A listen cut during the breath before the first
/// word (the app going inactive under Control Centre or a system prompt, the page listening again) says it all
/// on the next listen; before, that cut used the answer up and every later tap listened to nothing.
@MainActor
final class SampleListening: Flows.Listening {
    /// Paper's answer (26MX-0).
    static let utterance = ["the", "investor", "call", "on", "thursday"]
    /// A breath before the first word, then a word about every 380 ms (a calm talker).
    static let firstWordAfter: Duration = .milliseconds(1200)
    static let wordGap: Duration = .milliseconds(380)
    /// The pause that ends an utterance.
    static let endAfter: Duration = .milliseconds(900)

    private let clock: any Clock<Duration>
    /// The words this listen hears (ON-10: Paper's; the questions: the sample person's answer).
    private let words: [String]
    private let ends: Bool
    /// With nothing (more) to say, the listen ends after the usual pause instead of staying open.
    private let quietEnds: Bool
    private let waits: Bool
    private var hasSpoken = false
    /// F321: when the last word landed, so the sample has a voice level for the listening glow and the bars.
    private var lastWord: Date?

    /// How loud a just-landed word reads, and how fast it falls quiet again (per second).
    static let wordLevel = 0.85 // literal-ok: a clear speaking voice on the 0...1 meter
    static let levelFall = 3.0 // literal-ok: quiet again in about a third of a second

    /// A simulated voice level, 0...1: each word is a soft peak that falls away, so the demo's glow warms as
    /// "sam" talks and cools in the pauses, as it does with a real voice.
    static func level(sinceWord elapsed: TimeInterval) -> Double {
        wordLevel * exp(-levelFall * max(elapsed, 0))
    }

    var level: Double? {
        guard continuation != nil, let lastWord else { return nil }
        return Self.level(sinceWord: Date().timeIntervalSince(lastWord))
    }

    private var continuation: AsyncStream<Flows.Heard>.Continuation?

    /// `ends`: the utterance ends and goes in (live); false holds it on the last, pending word.
    /// `waits`: false hands the whole utterance over at once (Paper's still, and tests).
    /// `utterance`: what is heard (QU.followups.a gives each question its own); empty hears nothing
    /// and leaves the ear open until it is stopped.
    init(
        clock: any Clock<Duration> = ContinuousClock(),
        ends: Bool = true,
        waits: Bool = true,
        utterance: [String] = SampleListening.utterance,
        quietEnds: Bool = false
    ) {
        self.quietEnds = quietEnds
        self.clock = clock
        words = utterance
        self.ends = ends
        self.waits = waits
    }

    func listen() -> AsyncStream<Flows.Heard> {
        stop()
        let (stream, continuation) = AsyncStream<Flows.Heard>.makeStream()
        self.continuation = continuation
        guard !hasSpoken, !words.isEmpty else {
            if quietEnds {
                endAfterQuiet(continuation)
            }
            return stream
        }
        let task = Task { [weak self, clock, ends, waits, words] in
            if waits {
                try? await clock.sleep(for: Self.firstWordAfter)
            }
            for count in 1 ... words.count {
                guard !Task.isCancelled else { return }
                // said from the first word on (F320): a listen cut before it leaves the whole answer to say
                self?.hasSpoken = true
                self?.lastWord = Date()
                if waits || count == words.count {
                    continuation.yield(.partial(Array(words.prefix(count))))
                }
                if waits, count < words.count {
                    try? await clock.sleep(for: Self.wordGap)
                }
            }
            guard ends else { return }
            if waits {
                try? await clock.sleep(for: Self.endAfter)
            }
            guard !Task.isCancelled else { return }
            continuation.yield(.ended)
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    /// The questions' mic on an answer already heard: a pause, then the listen ends.
    private func endAfterQuiet(_ continuation: AsyncStream<Flows.Heard>.Continuation) {
        let quiet = Task { [clock] in
            try? await clock.sleep(for: Self.endAfter)
            guard !Task.isCancelled else { return }
            continuation.yield(.ended)
            continuation.finish()
        }
        continuation.onTermination = { _ in quiet.cancel() }
    }

    func finish() {
        continuation?.yield(.ended)
        stop()
    }

    func stop() {
        continuation?.finish()
        continuation = nil
    }
}
#endif
