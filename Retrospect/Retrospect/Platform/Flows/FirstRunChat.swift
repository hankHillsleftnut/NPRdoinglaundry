//
//  FirstRunChat.swift
//  O.chat (founder, 24 Dec: "the onboarding is very thorough, it's chat based ... deeply conversational"): the
//  off switch for the questions as one running chat, and the words Retro has of its own for it: one smaller question
//  after a very short answer, and why each question is asked. These are the built-in set. They are what the chat
//  uses until the brain chooses the next question, and whenever the brain is off, slow or out of reach.
//  Pure: nothing here logs, and nothing keeps the words.
//
import Foundation

extension Flows {
    /// The questions as a chat. False: the first run is exactly as it was, one question at a time.
    /// A Debug build turns it on with the launch argument `-OnboardingChat`; a Release build never reads it.
    static var chatInFirstRun: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-OnboardingChat")
        #else
        false
        #endif
    }

    enum FirstRunChat {
        /// An answer of this many words or fewer may get one smaller question.
        static let shortAnswerWords = 3

        /// A plain "nothing" is an answer: it closes the subject, so nothing smaller is asked.
        static let closes: Set<String> = [
            "no", "nope", "none", "nothing", "nothing really", "not really", "not much", "nothing much", "nah", "no one", "nobody",
        ]

        /// The smaller question after `answer`, or nil when the answer stands as it is. Where someone lives is a
        /// whole answer in one word, so the first question never has one.
        static func smallerQuestion(after answer: String, to key: QuestionKey) -> String? {
            let spoken = VoiceRules.tokens([answer]).filter { !$0.isEmpty && !VoiceRules.fillers.contains($0) }
            guard !spoken.isEmpty, !closes.contains(spoken.joined(separator: " ")) else { return nil }
            if VoiceRules.read([answer]).intent == .dontKnow {
                return whenUnsure[key]
            }
            return spoken.count <= shortAnswerWords ? whenShort[key] : nil
        }

        /// After a few words: the same subject, one step more concrete.
        static let whenShort: [QuestionKey: String] = [
            .workingOn: "what's the hard part of it right now?",
            .onYourMind: "what about it keeps coming back?",
            .careMost: "what does looking after that take, in a normal week?",
            .struggle: "when did it last get in your way?",
        ]

        /// After "i don't know": something easier to reach for.
        static let whenUnsure: [QuestionKey: String] = [
            .workingOn: "that's okay. what did you spend most of yesterday on?",
            .onYourMind: "that's okay. what was the first thing you thought about today?",
            .careMost: "that's okay. who or what would you drop everything for?",
            .struggle: "that's okay. is there something small you keep putting off?",
        ]

        /// The answer to "why do you ask?", for the question on screen.
        static let reasons: [QuestionKey: String] = [
            .namePlace: "so i can picture where your days happen. a city is plenty.",
            .workingOn: "so i start from what you're trying to do, instead of guessing.",
            .onYourMind: "it tells me where to start with you.",
            .careMost: "so i know what matters to you when things pull in different directions.",
            .struggle: "so i know what's hard right now. say as little as you like, or say skip.",
        ]

        /// Typed "go back" with nothing before it.
        static let nothingBefore = "this is the first one. there's nothing before it."

        /// When the person goes on typing after the last question and no reply could be written.
        static let goOn = "go on."

        /// Everything Retro may say of its own in the chat, so its audio can be fetched ahead.
        static func spokenLines(for keys: [QuestionKey]) -> [String] {
            [nothingBefore] + keys.flatMap { [whenShort[$0], whenUnsure[$0], reasons[$0]].compactMap(\.self) }
        }
    }
}
