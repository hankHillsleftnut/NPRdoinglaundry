//
//  SampleFirstRunData.swift
//  P02.min: first run's questions on sample data, in memory. It conforms to `Flows.FirstRun`
//  exactly as the live seam will (PL3.3a.min), so mounting swaps one line and nothing on screen
//  changes. It also carries the simulated ear (founder decision 4): per question, #201's
//  SampleListening hears what sam says, so the page answers out loud on its own.
//  Deterministic: the pretend save waits on the injected clock, nothing is random,
//  and the words are never kept beyond the answer count (nothing is logged).
//
import Foundation
import Observation

#if DEBUG
/// The sample's starting points (launcher states `questions`, `questions-resume`, `questions-offline`).
enum FirstRunScenario: String, CaseIterable {
    /// Nothing answered yet.
    case questions
    /// The first three answered: the page opens on the fourth.
    case questionsResume = "questions-resume"
    /// Every answer fails as if offline: the words stay on screen.
    case questionsOffline = "questions-offline"
    /// Paper's listening frame (1F6C-0), held: sam's Q1 words heard at once, "london" still soft,
    /// never ending (the comparison still, like ON-10's `getting-ready-still`).
    case questionsStill = "questions-still"
    /// Paper's quick-answers frame (05 MGZ-0): its one question with its five chips. Launcher only:
    /// no question in the flow carries chips until the founder names them (QC-1).
    case questionsQuick = "questions-quick"
    /// O.chat: the questions as one running chat, nothing answered yet.
    case questionsChat = "questions-chat"
    /// O.chat: reopened with three answered: the chat so far, then the fourth question.
    case questionsChatResume = "questions-chat-resume"
    /// O.chat: every answer fails as if offline: the words leave the chat and wait in the field.
    case questionsChatOffline = "questions-chat-offline"
    /// O.chat's film: plays the chat by itself, spoken first, then typed (a question back, a short answer).
    case questionsChatWalkthrough = "questions-chat-walkthrough"

    var isChat: Bool {
        switch self {
        case .questionsChat, .questionsChatResume, .questionsChatOffline, .questionsChatWalkthrough: true
        case .questions, .questionsResume, .questionsOffline, .questionsStill, .questionsQuick: false
        }
    }

    var isResume: Bool {
        self == .questionsResume || self == .questionsChatResume
    }

    /// The words behind the answered questions, for the chat to show again.
    @MainActor
    var kept: [Flows.QuestionKey: String] {
        guard self == .questionsChatResume else { return [:] }
        let answered = Flows.FirstRunQuestion.core.prefix(3).map(\.key)
        return Dictionary(uniqueKeysWithValues: answered.map { ($0, (SampleFirstRunData.spoken[$0] ?? []).joined(separator: " ")) })
    }
}

extension Flows.FirstRunQuestion {
    /// Paper ON-4a quick answers (MGZ-0): the question MHO-0 and the chips MHK-0…MHA-0, word for word.
    /// `reading.watching` is contract 01's key for this question.
    static let paperQuickAnswers = Self(
        key: .readingWatching,
        text: "what news do you actually follow?",
        quickAnswers: ["tech", "markets", "football", "climate", "not really any"]
    )
}

@MainActor
@Observable
final class SampleFirstRunData: Flows.FirstRun {
    let questions: [Flows.FirstRunQuestion]
    private(set) var answeredKeys: Set<Flows.QuestionKey>
    /// How many answers were handed over, and how many times the questions were finished
    /// (tests read these; the words themselves are not kept).
    private(set) var answerCount = 0
    private(set) var finishCount = 0
    /// Whether answers fail as if offline. Tests and the offline scenario set it.
    var isOffline: Bool
    /// One ear per question, made on first use, so a second listen to a question hears nothing new.
    @ObservationIgnored private var ears: [Flows.QuestionKey: SampleListening] = [:]
    /// The held still: every ear hands its words over at once and never ends.
    @ObservationIgnored private let holdsStill: Bool

    @ObservationIgnored private let clock: any Clock<Duration>
    /// The voice loop on sample data (`-SampleVoice heard|silent`, for film strips of F338 to F340); nil: Retro
    /// never speaks, as before.
    @ObservationIgnored private let sampleVoice: SampleVoice?

    /// How long the pretend save takes (short: a typed answer saves on the phone first).
    static let saveDelay: Duration = .milliseconds(250)

    init(
        scenario: FirstRunScenario,
        questions: [Flows.FirstRunQuestion] = Flows.FirstRunQuestion.core,
        clock: any Clock<Duration> = ContinuousClock(),
        voice: SampleVoice.Mode? = SampleVoice.Mode(rawValue: UserDefaults.standard.string(forKey: "SampleVoice") ?? "")
    ) {
        self.questions = scenario == .questionsQuick ? [.paperQuickAnswers] : questions
        self.clock = clock
        sampleVoice = (voice ?? (scenario == .questionsChatWalkthrough ? .heard : nil)).map { SampleVoice(mode: $0, clock: clock) }
        isOffline = scenario == .questionsOffline || scenario == .questionsChatOffline
        holdsStill = scenario == .questionsStill
        answeredKeys = scenario.isResume ? Set(questions.prefix(3).map(\.key)) : []
    }

    func answer(_ key: Flows.QuestionKey, text _: String, given _: Flows.FirstRunQuestion.Given) async -> Flows.AnswerOutcome {
        try? await clock.sleep(for: Self.saveDelay)
        answerCount += 1
        if isOffline {
            return .failedKept(.network)
        }
        answeredKeys.insert(key)
        return .saved
    }

    /// The sample person's answer to `key`, heard word by word on this data's clock (a question it
    /// has no words for, like Paper's quick-answers frame, leaves the ear open and quiet).
    func listening(for key: Flows.QuestionKey) -> (any Flows.Listening)? {
        if let ear = ears[key] {
            return ear
        }
        // a scripted answer, once; listening to it again ends after a quiet (nothing new to hear)
        let words = Self.spoken[key] ?? []
        let ear = holdsStill
            ? SampleListening(clock: clock, ends: false, waits: false, utterance: words)
            : SampleListening(clock: clock, utterance: words, quietEnds: !words.isEmpty)
        ears[key] = ear
        return ear
    }

    /// What sam says to each question (QC-4: Q1 is Paper's 1F6C-0 "i'm in" · "london", place only since F63 asks
    /// only where they are based; the rest are sample-only lines for the demo, never product copy). One entry =
    /// one word landing.
    static let spoken: [Flows.QuestionKey: [String]] = [
        .namePlace: ["i'm in", "london."],
        .yearFromNow: ["the", "seed", "is", "raised,", "and", "i", "sleep", "before", "midnight."],
        .careMost: ["my", "sister,", "my", "health,", "and", "the", "team."],
        .onYourMind: ["the", "raise.", "the", "investor", "call", "on", "thursday."],
        .struggle: ["sleep.", "i", "keep", "pushing", "bedtime", "past", "one."],
        .workingOn: ["retrospect.", "it's", "going,", "slower", "than", "i'd", "like."],
        .keepMeaning: ["running", "in", "the", "mornings.", "work", "keeps", "winning."],
        .yesterday: ["a", "long", "day.", "demo", "prep,", "lunch", "with", "maya,", "too", "many", "calls."],
        .people: ["maya.", "and", "my", "brother;", "i", "should", "call", "him", "more."],
    ]

    func finishQuestions() async {
        finishCount += 1
    }

    var voice: (any Platform.Speech.Speaking)? {
        sampleVoice
    }

    /// What Retro says back to sam's answers when the sample has a voice (sample-only lines, never product copy;
    /// live, the reflect door writes them).
    func reflect(question: String, answer _: String) async -> String? {
        guard sampleVoice != nil, let key = questions.first(where: { $0.text == question })?.key else { return nil }
        try? await clock.sleep(for: Self.reflectDelay)
        return Self.reflections[key]
    }

    static let reflectDelay: Duration = .milliseconds(700)
    static let reflections: [Flows.QuestionKey: String] = [
        .namePlace: "london. a good place to start from.",
        .workingOn: "building retrospect, slower than you'd like. noted.",
        .onYourMind: "the raise is sitting on you this week.",
        .careMost: "your sister, your health, and the team.",
        .struggle: "sleep keeps losing to one more hour.",
    ]
}

/// Retro's voice on sample data: no sound (the simulator has no server voice), only the time a real clip takes.
/// `heard` holds the floor about as long as the line takes to say; `silent` is the voice door failing, so the page
/// shows the line instead.
@MainActor
final class SampleVoice: Platform.Speech.Speaking {
    enum Mode: String {
        case heard, silent
    }

    /// About a calm speaking pace.
    static let perCharacter: Duration = .milliseconds(55)

    private let mode: Mode
    private let clock: any Clock<Duration>
    private var saying: Task<Void, Never>?

    init(mode: Mode, clock: any Clock<Duration>) {
        self.mode = mode
        self.clock = clock
    }

    func speak(_ text: String) async -> Platform.Speech.Spoken {
        guard mode == .heard else { return .silent }
        saying?.cancel()
        let clock = clock
        let task = Task<Void, Never> {
            _ = try? await clock.sleep(for: Self.perCharacter * text.count)
        }
        saying = task
        await task.value
        return task.isCancelled ? .stopped : .heard
    }

    func stop() {
        saying?.cancel()
    }
}
#endif
