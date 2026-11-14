//
//  VoiceTurn.swift
//  WK.onboarding-voice: the turn-taking of onboarding's spoken conversation, as one pure state machine
//  (scopes/WK.onboarding-voice.md, "Turn-taking"). Question, answer, pause; after the pause the answer is
//  accepted, Retro reflects it back, then asks the next question. The questions model drives it and does the
//  side effects (speaking, listening, sending); this only says where a turn goes next.
//
import Foundation

enum VoiceTurn {
    enum Phase: Equatable, Sendable {
        /// Retro is asking the question out loud (the ear is already open, so talking over it is heard).
        case questionSpeaking
        /// The ear is open and the person has the floor.
        case listening
        /// Words were heard, then a quiet: they may be thinking (the grace is `VoiceRules.quiet(after:)`).
        case thinkingPause
        /// The quiet ran out (or they said "that's it"): the answer is taken.
        case answerComplete
        /// Retro is saying its reflection of the answer.
        case reflecting
        /// On to the next question.
        case nextQuestion
        /// No spoken turn: the person types (mic off, no ear, an interruption, or a failure kept in the field).
        case typing
    }

    enum Event: Equatable, Sendable {
        /// A question is on screen; `speaks` when Retro will say it.
        case questionShown(speaks: Bool)
        /// Retro finished saying the question.
        case questionSpoken
        /// The person spoke over the question (words that aren't Retro's echo).
        case bargedIn
        /// New words were heard.
        case heard
        /// A quiet after words (`VoiceTiming.pauseNoticed`).
        case paused
        /// The ear ended the answer.
        case accepted
        /// The answer was kept and Retro has something to say back.
        case kept
        /// The reflection has been said (or its fallback).
        case reflected
        /// A command that asks the question again ("repeat that", a question back answered, "go back").
        case askAgain
        /// A command that keeps listening without sending ("hold on", nothing heard).
        case keepListening
        /// The turn moves on without a reflection (skip, a typed answer).
        case moveOn
        /// Mic off, typing, an interruption, or an answer that wasn't kept.
        case typed
    }

    /// Where a turn goes next. An event that doesn't fit the phase leaves it where it is.
    static func next(_ phase: Phase, _ event: Event) -> Phase {
        switch event {
        case let .questionShown(speaks):
            speaks ? .questionSpeaking : .listening
        case .typed:
            .typing
        default:
            within(phase, event)
        }
    }

    /// The moves inside one question's turn.
    private static func within(_ phase: Phase, _ event: Event) -> Phase {
        switch (phase, event) {
        case (.questionSpeaking, .questionSpoken), (.questionSpeaking, .bargedIn), (.listening, .heard), (.thinkingPause, .heard):
            .listening
        case (.listening, .paused):
            .thinkingPause
        case (.listening, .accepted), (.thinkingPause, .accepted), (.questionSpeaking, .accepted):
            .answerComplete
        case (.answerComplete, .kept):
            .reflecting
        case (.reflecting, .reflected), (.answerComplete, .moveOn), (.typing, .moveOn):
            .nextQuestion
        case (.answerComplete, .askAgain), (.listening, .askAgain), (.thinkingPause, .askAgain):
            .questionSpeaking
        case (.answerComplete, .keepListening), (.typing, .keepListening):
            .listening
        default:
            phase
        }
    }
}
