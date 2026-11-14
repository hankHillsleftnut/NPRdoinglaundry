@testable import Retrospect
import Testing

/// WK.onboarding-voice: the turn-taking state machine, as the scope's table.
struct VoiceTurnTests {
    typealias Phase = VoiceTurn.Phase

    @Test("every move in the scope's table", arguments: [
        (Phase.nextQuestion, VoiceTurn.Event.questionShown(speaks: true), Phase.questionSpeaking),
        (.nextQuestion, .questionShown(speaks: false), .listening),
        (.typing, .questionShown(speaks: true), .questionSpeaking),
        (.questionSpeaking, .questionSpoken, .listening),
        (.questionSpeaking, .bargedIn, .listening),
        (.listening, .paused, .thinkingPause),
        (.thinkingPause, .heard, .listening),
        (.listening, .accepted, .answerComplete),
        (.thinkingPause, .accepted, .answerComplete),
        (.answerComplete, .kept, .reflecting),
        (.reflecting, .reflected, .nextQuestion),
        (.answerComplete, .moveOn, .nextQuestion),
        (.answerComplete, .askAgain, .questionSpeaking),
        (.answerComplete, .keepListening, .listening),
        (.listening, .typed, .typing),
        (.reflecting, .typed, .typing),
        (.questionSpeaking, .typed, .typing),
    ])
    func move(from: Phase, event: VoiceTurn.Event, to: Phase) {
        #expect(VoiceTurn.next(from, event) == to)
    }

    @Test("an event that doesn't fit leaves the turn where it is", arguments: [
        (Phase.reflecting, VoiceTurn.Event.heard),
        (.reflecting, .bargedIn),
        (.typing, .paused),
        (.nextQuestion, .accepted),
        (.questionSpeaking, .paused),
        (.listening, .reflected),
    ])
    func stays(phase: Phase, event: VoiceTurn.Event) {
        #expect(VoiceTurn.next(phase, event) == phase)
    }

    @Test("one whole spoken turn: question, answer, pause, accept, reflect, next")
    func wholeTurn() {
        let events: [VoiceTurn.Event] = [.questionShown(speaks: true), .questionSpoken, .heard, .paused, .heard, .paused, .accepted, .kept, .reflected]
        let phases = events.reduce(into: [Phase.typing]) { phases, event in
            phases.append(VoiceTurn.next(phases.last ?? .typing, event))
        }
        #expect(phases == [
            .typing, .questionSpeaking, .listening, .listening, .thinkingPause, .listening, .thinkingPause, .answerComplete,
            .reflecting, .nextQuestion,
        ])
    }
}
