//
//  FirstRun.swift
//  First run's seam (contract 01 §1, §4; ui-engineer.md §4): the questions Retro asks after
//  "begin" (ON-3–9) and the `Flows.FirstRun` protocol the questions page reads. The views
//  build against it on sample data (P02.min); the live side (PL3.3a.min) answers through the
//  outbox. The app owns the question copy; the server only ever sees the key.
//
import Foundation
import Observation

extension Flows {
    /// Contract 01 §1's closed list of question keys; a key the app doesn't know decodes to
    /// `unknown` and is never asked.
    enum QuestionKey: String, ContractEnum {
        case namePlace = "name.place"
        case yearFromNow = "year.from.now"
        case careMost = "care.most"
        case onYourMind = "on.your.mind"
        /// Founder, 26 Oct (DECISIONS "new onboarding question"): asked right after `onYourMind`.
        /// App sample only until the attach phase: the backend door refuses keys it doesn't know yet.
        case struggle
        case workingOn = "working.on"
        case keepMeaning = "keep.meaning"
        /// Retired, never asked (BE.questions); stays decodable so an older build's row is never refused.
        case highLow = "high.low"
        case people
        /// Retired, never asked (BE.questions).
        case howStraight = "how.straight"
        case yesterday
        /// Retired, never asked (BE.questions).
        case readingWatching = "reading.watching"
        case thisWeek = "this.week"
        case unknown
    }

    /// One question: its key and the words Retro asks it with.
    struct FirstRunQuestion: Hashable, Sendable, Identifiable {
        /// How an answer was given (contract 01 §1). 0.1 only types (the keyboard's dictation
        /// counts as typed); `skipped` is never sent (no skip, founder rule).
        enum Given: String, ContractEnum {
            case voice, typed, skipped, unknown
        }

        let key: QuestionKey
        let text: String
        /// Likely answers offered as chips under the question (Paper c:onboarding/quick-answers MH9-0);
        /// none by default. Tapping one adds its words to the composer; nothing is sent until send.
        var quickAnswers: [String] = []

        var id: QuestionKey {
            key
        }

        /// The 5 questions asked before the first episode, light to deep (F337, founder, 16 Nov: "ask them a couple
        /// questions about themselves and then like order the questions in increasing intensity"): where you are, what
        /// you are working on, what is on your mind, what you care about most, what you are struggling with. The
        /// first two come before privacy and connect ("a couple about themselves"), the other three after.
        /// `this.week` stays on getting ready (dreaming). The first is Paper ON-3–9's frame.
        static let core: [Self] = [
            Self(key: .namePlace, text: "first, where are you based?"),
            Self(key: .workingOn, text: "what are you working on right now, and how is it actually going?"),
            Self(key: .onYourMind, text: "what's been taking up most of your head lately?"),
            Self(key: .careMost, text: "what do you care about most: the things you'd protect even if they cost you?"),
            Self(
                key: .struggle,
                text: "what's one thing you're really struggling with these days that could be really important?"
            ),
        ]

        /// TODO(F337): these four left onboarding on 16 Nov and move to the journal over the first days (Retro asks
        /// one when the day is quiet). Not built yet: nothing asks them now. The backend still accepts their keys
        /// (`profile.ts`), so answers kept from earlier first runs stay valid. Kept here so the words are not lost.
        static let laterInTheJournal: [Self] = [
            Self(
                key: .yearFromNow,
                text: "picture a year from now, and everything has gone as well as it realistically could. what does your life look like?"
            ),
            Self(key: .keepMeaning, text: "what's one thing you keep meaning to change, and what's gotten in the way so far?"),
            Self(
                key: .yesterday,
                text: "walk me through yesterday: what you did, who you saw, what you'd have skipped."
            ),
            Self(key: .people, text: "who would you call if something went wrong? anyone you wish you saw more?"),
        ]
    }

    /// What handing an answer to the seam did. Neither case carries the person's words.
    enum AnswerOutcome: Hashable, Sendable {
        /// Kept on the phone and on its way: the page moves on.
        case saved
        /// Not kept: the page keeps the words on screen and stays on the question.
        case failedKept(Failure)
    }

    /// Everything the questions page reads and does. Actions never throw to a view.
    @MainActor
    protocol FirstRun: AnyObject, Observable {
        /// The questions to ask, in order.
        var questions: [FirstRunQuestion] { get }
        /// The keys already answered on this phone (resume starts at the first one not in it).
        var answeredKeys: Set<QuestionKey> { get }
        /// The ear for one question (QU.followups.a: the questions answer out loud); nil = typed
        /// only, the default and the live seam until a recogniser lands (VC.1).
        func listening(for key: QuestionKey) -> (any Listening)?

        /// Retro's voice for the spoken conversation (WK.onboarding-voice); nil = Retro never speaks (the sample,
        /// most tests, no ear).
        var voice: (any Platform.Speech.Speaking)? { get }
        /// The person said no to the mic or speech recognition (O6).
        var voiceRefused: Bool { get }
        /// A short line said back after a spoken answer (`POST /v2/onboarding/reflect`); nil when there is none.
        /// The page waits `VoiceTiming.reflectTimeout` for it, then says its own.
        func reflect(question: String, answer: String) async -> String?

        /// Hands one answer over. `.saved` adds `key` to `answeredKeys`.
        func answer(_ key: QuestionKey, text: String, given: FirstRunQuestion.Given) async -> AnswerOutcome
        /// Every question is answered: the page calls this once, then reports done to its host.
        func finishQuestions() async
    }

    /// What the phone hears while Retro listens (ON-10 getting ready, GR.ready). The sample plays an
    /// invented utterance; the recogniser plugs in here later. Never logged: the words are the person's.
    enum Heard: Equatable, Sendable {
        /// The words of the utterance so far, in order. The last one may still change (it is pending).
        case partial([String])
        /// The mic stopped without sending. Keep these words in the editable draft.
        case timedOut([String])
        /// The utterance is final and the answer can go in (onboarding: the quiet after speech, `VoiceTiming`'s grace,
        /// or a spoken "that's it").
        case ended
    }

    /// Listening for one page. `listen()` streams what is heard until the page stops it (or the
    /// stream ends); `finish()` sends on Done, while `stop()` closes it without sending.
    @MainActor
    protocol Listening: AnyObject {
        func listen() -> AsyncStream<Heard>
        func finish()
        func stop()
        /// The live voice level, 0...1, or nil when there is none to show (the bars then rest).
        var level: Double? { get }
        /// F320: iOS is asking the person for the mic or speech recognition right now. Its prompt makes the app
        /// inactive; that is not the person leaving, so the page keeps listening behind it.
        var isAskingAccess: Bool { get }
    }
}

extension Flows.Listening {
    var level: Double? {
        nil
    }

    var isAskingAccess: Bool {
        false
    }
}

extension Flows.FirstRun {
    /// No ear by default: the questions are typed only.
    func listening(for _: Flows.QuestionKey) -> (any Flows.Listening)? {
        nil
    }

    /// No voice by default: Retro doesn't speak.
    var voice: (any Platform.Speech.Speaking)? {
        nil
    }

    var voiceRefused: Bool {
        false
    }

    /// No reflection by default: the page says its own acknowledgement.
    func reflect(question _: String, answer _: String) async -> String? {
        nil
    }
}
