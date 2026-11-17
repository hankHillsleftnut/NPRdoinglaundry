import Foundation
@testable import Retrospect
import Testing

/// WK.onboarding-voice: the rules on the transcript, as tables of utterances. Change a phrase list in
/// `VoiceRules`, and the table says what moved.
struct VoiceRulesTests {
    typealias Intent = VoiceRules.Intent

    /// The words as the recogniser gives them (one entry may hold several words, as in the tests' ears).
    private static func words(_ text: String) -> [String] {
        text.split(separator: " ").map(String.init)
    }

    @Test("what an utterance asks for", arguments: [
        // answers, including the short and the unsure
        ("i'm in london.", Intent.answer),
        ("yes", .answer),
        ("no", .answer),
        ("london", .answer),
        ("the work is done", .answer),
        ("i'm working on the app, but i keep going back and forth", .answer),
        ("I don't know", .dontKnow),
        ("um, not sure", .dontKnow),
        ("no idea", .dontKnow),
        // commands, said alone (fillers and softeners around them don't matter)
        ("can you repeat that?", .repeatQuestion),
        ("sorry, what?", .repeatQuestion),
        ("what was the question", .repeatQuestion),
        ("skip", .skip),
        ("okay, next question please", .skip),
        ("I don\u{2019}t want to answer that", .skip),
        ("i'd rather not say", .skip),
        ("go back", .goBack),
        ("no wait, go back", .goBack),
        ("change my last answer", .goBack),
        ("wait", .holdOn),
        ("um, hold on, let me think", .holdOn),
        // a question back to Retro
        ("why do you ask?", .askedBack),
        ("what do you mean by that?", .askedBack),
        ("is this private for you?", .askedBack),
        // a command inside an answer is part of the answer
        ("i'd skip breakfast if i could", .answer),
        ("i want to go back to school", .answer),
    ])
    func intent(utterance: String, expected: Intent) {
        #expect(VoiceRules.read(Self.words(utterance)).intent == expected, "\(utterance)")
    }

    @Test("a trailing \"that's it\" ends the answer early and isn't sent; alone it sends nothing")
    func finishedEarly() {
        let reading = VoiceRules.read(Self.words("i'm in london, that's it"))
        #expect(reading.answer == "i'm in london")
        #expect(reading.finishedEarly)
        #expect(reading.intent == .answer)
        #expect(VoiceRules.read(Self.words("that's it.")) == VoiceRules.Reading(intent: .answer, answer: "", finishedEarly: true))
        #expect(VoiceRules.read(Self.words("the work is done")).answer == "the work is done")
        #expect(!VoiceRules.read(Self.words("the work is done")).finishedEarly)
    }

    @Test("the quiet each utterance earns before it is accepted", arguments: [
        ("i'm in london.", VoiceTiming.acceptAfterQuiet),
        ("yes", VoiceTiming.acceptAfterOpen),
        ("yes.", VoiceTiming.acceptAfterQuiet),
        ("is it going well?", VoiceTiming.acceptAfterQuiet),
        ("i don't know", VoiceTiming.acceptAfterOpen),
        // still thinking: filler, a joining word, a comma, a correction
        ("it's going, slower than i'd like.", VoiceTiming.acceptAfterQuiet),
        ("the people i care about.", VoiceTiming.acceptAfterQuiet),
        ("slower than i'd like", VoiceTiming.graceAfterUnfinished),
        ("i'm in london and.", VoiceTiming.graceAfterUnfinished),
        ("um.", VoiceTiming.graceAfterUnfinished),
        ("i'm in um", VoiceTiming.graceAfterUnfinished),
        ("i'm in london and", VoiceTiming.graceAfterUnfinished),
        ("i'm in london,", VoiceTiming.graceAfterUnfinished),
        ("paris, actually no", VoiceTiming.graceAfterUnfinished),
        ("uh", VoiceTiming.graceAfterUnfinished),
        // asked for a moment
        ("hold on", VoiceTiming.graceAfterHoldOn),
        ("i'm in london, wait", VoiceTiming.graceAfterHoldOn),
        // commands and an early finish are quick
        ("skip", VoiceTiming.commandQuiet),
        ("go back", VoiceTiming.commandQuiet),
        ("can you repeat that", VoiceTiming.commandQuiet),
        ("london, that's it", VoiceTiming.commandQuiet),
    ])
    func quiet(utterance: String, expected: Duration) {
        #expect(VoiceRules.quiet(after: Self.words(utterance)) == expected, "\(utterance)")
    }

    @Test("a pause after filler or an unfinished sentence gets longer grace than after a finished one")
    func unfinishedGetsLonger() {
        #expect(VoiceTiming.graceAfterUnfinished > VoiceTiming.acceptAfterQuiet)
        #expect(VoiceTiming.graceAfterHoldOn > VoiceTiming.graceAfterUnfinished)
        #expect(VoiceTiming.commandQuiet < VoiceTiming.acceptAfterQuiet)
        #expect(VoiceTiming.acceptAfterOpen > VoiceTiming.acceptAfterQuiet)
        #expect(VoiceTiming.graceAfterUnfinished > VoiceTiming.acceptAfterOpen)
        // F371: a short base window (0.6 to 1.2 s), shorter after a complete sentence; F47's 5 s is superseded
        #expect(VoiceTiming.acceptAfterQuiet == .milliseconds(800))
        #expect(VoiceTiming.acceptAfterOpen <= .milliseconds(1200))
        #expect(VoiceTiming.acknowledgeAfter == .milliseconds(400), "the \"mm.\" only when slower than 0.4 s")
        #expect(VoiceTiming.reflectTimeout == .seconds(4))
    }

    @Test("Retro's own voice at the start of what's heard is dropped; one shared word is kept")
    func echo() {
        let said = ["first, where are you based?"]
        #expect(VoiceRules.withoutEcho(Self.words("first where are you"), of: said).isEmpty)
        #expect(VoiceRules.withoutEcho(Self.words("where are you based i'm in london"), of: said) == Self.words("i'm in london"))
        #expect(VoiceRules.withoutEcho(Self.words("based in london"), of: said) == Self.words("based in london"))
        #expect(VoiceRules.withoutEcho(Self.words("i'm in london"), of: []) == Self.words("i'm in london"))
    }

    @Test("over 8,000 characters is too long; 8,000 is not")
    func tooLong() {
        #expect(!VoiceRules.isTooLong(String(repeating: "a", count: 8000)))
        #expect(VoiceRules.isTooLong(String(repeating: "a", count: 8001)))
        #expect(!VoiceRules.isTooLong("  " + String(repeating: "a", count: 8000) + "  "))
    }
}
