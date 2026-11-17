import Foundation
import Observation
@testable import Retrospect

/// The doubles the spoken-conversation tests share (QuestionsVoiceTests, QuestionsReflectAheadTests).
// MARK: - Test doubles

struct VoiceSent: Equatable {
    let key: Flows.QuestionKey
    let text: String
    let given: Flows.FirstRunQuestion.Given
}

struct ReflectCall: Equatable {
    let question: String
    let answer: String
}

/// Counts every moment the ear and Retro's voice were both on (F339: there must be none).
@MainActor
final class Overlap {
    var speaking = false
    var listening = false
    private(set) var violations = 0
    private(set) var checks = 0

    func check() {
        checks += 1
        if speaking, listening {
            violations += 1
        }
    }
}

/// Retro's voice, recorded. `holds` keeps it talking until `finish()` (it ends) or `stop()` (it is cut off).
@MainActor
final class SpyVoice: Platform.Speech.Speaking {
    private(set) var lines: [String] = []
    private(set) var stops = 0
    private(set) var prepared: [String] = []
    private(set) var rests = 0
    private(set) var warmed: [String] = []
    var holds = false
    /// The line takes a few turns of the run loop to say, so an ear opened too early would overlap it.
    var takesTime = false
    var result: Platform.Speech.Spoken = .heard
    var overlap: Overlap?
    var onSpeak: (String) -> Void = { _ in }
    private var waiting: CheckedContinuation<Platform.Speech.Spoken, Never>?

    func prepare(_ lines: [String]) {
        prepared += lines
    }

    func warm(_ line: String) {
        warmed.append(line)
    }

    func speak(_ text: String) async -> Platform.Speech.Spoken {
        lines.append(text)
        onSpeak(text)
        guard result == .heard else { return result }
        overlap?.speaking = true
        overlap?.check()
        defer {
            overlap?.check()
            overlap?.speaking = false
        }
        if holds {
            return await withCheckedContinuation { waiting = $0 }
        }
        if takesTime {
            for _ in 0 ..< 50 {
                await Task.yield()
                overlap?.check()
            }
        }
        return .heard
    }

    /// The line ends by itself.
    func finish() {
        waiting?.resume(returning: .heard)
        waiting = nil
    }

    func stop() {
        stops += 1
        waiting?.resume(returning: .stopped)
        waiting = nil
    }

    func rest() {
        rests += 1
        waiting?.resume(returning: .stopped)
        waiting = nil
    }
}

/// An ear the test speaks into: each word extends the utterance so far. Closed, it hears nothing.
@MainActor
final class TalkingEar: Flows.Listening {
    private(set) var listens = 0
    var overlap: Overlap?
    private var continuation: AsyncStream<Flows.Heard>.Continuation?
    private var spoken: [String] = []

    var isOpen: Bool {
        continuation != nil
    }

    /// A voice at the mic that the recogniser has not turned into words yet (nil: quiet).
    var loud: Double?

    var level: Double? {
        isOpen ? loud : nil
    }

    func listen() -> AsyncStream<Flows.Heard> {
        listens += 1
        spoken = []
        let (stream, continuation) = AsyncStream.makeStream(of: Flows.Heard.self)
        self.continuation = continuation
        overlap?.listening = true
        overlap?.check()
        return stream
    }

    func finish() {
        continuation?.yield(.ended)
        continuation?.finish()
        continuation = nil
        overlap?.listening = false
    }

    func stop() {
        continuation?.finish()
        continuation = nil
        overlap?.listening = false
    }

    func word(_ text: String) {
        spoken.append(text)
        continuation?.yield(.partial(spoken))
    }

    func say(_ event: Flows.Heard) {
        continuation?.yield(event)
    }
}

/// A first run with an ear, Retro's voice and a reflect door the test controls.
@MainActor
@Observable
final class VoicedFirstRun: Flows.FirstRun {
    let questions = Flows.FirstRunQuestion.core
    var answeredKeys: Set<Flows.QuestionKey> = []
    @ObservationIgnored let ear = TalkingEar()
    @ObservationIgnored let speaker = SpyVoice()
    @ObservationIgnored var refused = false
    @ObservationIgnored var reflection: () async -> String? = { "you're in london. got it." }
    @ObservationIgnored private(set) var sent: [VoiceSent] = []
    @ObservationIgnored private(set) var reflected: [ReflectCall] = []

    var voice: (any Platform.Speech.Speaking)? {
        speaker
    }

    var voiceRefused: Bool {
        refused
    }

    func listening(for _: Flows.QuestionKey) -> (any Flows.Listening)? {
        ear
    }

    func reflect(question: String, answer: String) async -> String? {
        reflected.append(ReflectCall(question: question, answer: answer))
        return await reflection()
    }

    func answer(_ key: Flows.QuestionKey, text: String, given: Flows.FirstRunQuestion.Given) async -> Flows.AnswerOutcome {
        sent.append(VoiceSent(key: key, text: text, given: given))
        answeredKeys.insert(key)
        return .saved
    }

    func finishQuestions() async {}
}
