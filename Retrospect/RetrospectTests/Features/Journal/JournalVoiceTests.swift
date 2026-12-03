import Foundation
@testable import Retrospect
import Testing

/// F576: the journal's message box listens. The mic is only there with an ear that can listen; the words land
/// in the box and join the draft when listening stops; nothing is sent by a pause.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct JournalVoiceTests {
    /// An ear the test plays by hand.
    @MainActor
    private final class ScriptedEar: Flows.JournalEar {
        var canListen = true
        var level: Double?
        var isAskingAccess = false
        private(set) var listens = 0
        private(set) var finishes = 0
        private(set) var stops = 0
        /// Words the recogniser still had on their way when the person stopped.
        var late: [String]?
        private var continuation: AsyncStream<Flows.JournalHeard>.Continuation?

        func listen() -> AsyncStream<Flows.JournalHeard> {
            listens += 1
            let (stream, continuation) = AsyncStream.makeStream(of: Flows.JournalHeard.self)
            self.continuation = continuation
            return stream
        }

        func say(_ event: Flows.JournalHeard) { continuation?.yield(event) }

        func finish() {
            finishes += 1
            if let late {
                continuation?.yield(.words(late))
            }
            continuation?.yield(.closed(.quiet))
            continuation?.finish()
            continuation = nil
        }

        func stop() {
            stops += 1
            continuation?.finish()
            continuation = nil
        }
    }

    private func settle(_ condition: () -> Bool) async {
        for _ in 0 ..< 5000 where !condition() {
            await Task.yield()
        }
        #expect(condition())
    }

    private func model(ear: ScriptedEar?, asked: Bool = true) -> JournalViewModel {
        let model = JournalViewModel(data: SampleJournalData(scenario: .full), today: SampleJournalContent.today)
        model.ear = ear
        model.voice = JournalVoice.offers(asked: asked, ear: ear)
        return model
    }

    // MARK: The flag

    @Test("the mic is offered only when the host asks for it and its ear can listen: never a dead control")
    func theFlag() {
        let ear = ScriptedEar()
        #expect(JournalVoice.offers(asked: true, ear: ear))
        #expect(!JournalVoice.offers(asked: false, ear: ear))
        #expect(!JournalVoice.offers(asked: true, ear: nil))
        ear.canListen = false
        #expect(!JournalVoice.offers(asked: true, ear: ear))
        // off by default: a page built without the flag has no mic and a tap on it does nothing
        let plain = JournalViewModel(data: SampleJournalData(scenario: .full), today: SampleJournalContent.today)
        #expect(!plain.voice)
        plain.talk()
        #expect(plain.composerMode == .muted)
        let unasked = model(ear: ScriptedEar(), asked: false)
        unasked.talk()
        #expect(unasked.composerMode == .muted)
    }

    // MARK: The words

    @Test("typed words, then heard words, are one draft: a single space between, none at the ends")
    func wordsJoin() {
        #expect(JournalVoice.text(typed: "", heard: []).isEmpty)
        #expect(JournalVoice.text(typed: "", heard: ["slept", "badly"]) == "slept badly")
        #expect(JournalVoice.text(typed: "today", heard: ["slept", "badly"]) == "today slept badly")
        #expect(JournalVoice.text(typed: "today ", heard: ["slept"]) == "today slept")
        #expect(JournalVoice.text(typed: "today\n", heard: ["slept"]) == "today\nslept")
        #expect(JournalVoice.text(typed: "today", heard: []) == "today")
        #expect(JournalVoice.text(typed: "today", heard: [" "]) == "today")
    }

    @Test("what the box says once the ear has closed: the way to settings when refused, nothing when words were kept")
    func notes() {
        #expect(JournalVoice.note(closed: .refused, heardAny: false) == .micOff)
        #expect(JournalVoice.note(closed: .quiet, heardAny: false) == nil)
        #expect(JournalVoice.note(closed: .quiet, heardAny: true) == nil)
        #expect(JournalVoice.note(closed: .interrupted, heardAny: true) == nil)
        #expect(JournalVoice.note(closed: .interrupted, heardAny: false) == .failed)
        #expect(JournalVoice.note(closed: .unavailable, heardAny: false) == .failed)
        #expect(JournalVoice.Note.micOff.line == VoiceRules.micOffLine)
        #expect(JournalVoice.Note.failed.line == JournalVoice.failedLine)
    }

    // MARK: The turns

    @Test("mic, words, quiet: the box listens, shows the words as they arrive, and keeps them as the draft; nothing is sent")
    func listenThenQuiet() async {
        let ear = ScriptedEar()
        let model = model(ear: ear)
        let sent = model.data.today.value?.count
        model.talk()
        #expect(model.composerMode == .listening)
        #expect(ear.listens == 1)
        #expect(model.voiceWords.isEmpty)
        ear.level = 0.6
        #expect(model.voiceLevel == 0.6)
        ear.say(.words(["slept"]))
        await settle { model.heard == ["slept"] }
        ear.say(.words(["slept", "badly"]))
        await settle { model.voiceWords == "slept badly" }
        // while it listens the draft is untouched: the words join it only when listening stops
        #expect(model.draft.isEmpty)
        ear.say(.closed(.quiet))
        await settle { model.composerMode == .muted }
        #expect(model.draft == "slept badly")
        #expect(model.heard.isEmpty)
        #expect(model.voiceNote == nil)
        #expect(model.data.today.value?.count == sent)
    }

    @Test("the mic again stops it: the last words still on their way are waited for, and a second turn carries on after them")
    func stopThenResume() async {
        let ear = ScriptedEar()
        let model = model(ear: ear)
        model.talk()
        ear.say(.words(["slept"]))
        await settle { model.heard.count == 1 }
        // the recogniser had not caught up when the mic was tapped: its last word still lands
        ear.late = ["slept", "badly"]
        model.stopTalking()
        #expect(ear.finishes == 1)
        #expect(ear.stops == 0)
        await settle { model.composerMode == .muted }
        #expect(model.draft == "slept badly")
        #expect(model.voiceNote == nil)
        ear.late = nil
        // a second tap while muted listens again, after what is already there
        model.talk()
        #expect(ear.listens == 2)
        ear.say(.words(["long", "day"]))
        await settle { model.voiceWords == "slept badly long day" }
        // a tap while it already listens opens nothing new
        model.talk()
        #expect(ear.listens == 2)
        model.stopTalking()
        await settle { model.composerMode == .muted }
        #expect(model.draft == "slept badly long day")
        // stopping when nothing listens does nothing
        model.stopTalking()
        model.closeVoice()
        #expect(ear.finishes == 2)
        #expect(ear.stops == 0)
    }

    @Test("stopped before a word: the box just types again, with no note")
    func stopBeforeAWord() async {
        let ear = ScriptedEar()
        let model = model(ear: ear)
        model.talk()
        model.stopTalking()
        await settle { model.composerMode == .muted }
        #expect(model.draft.isEmpty)
        #expect(model.voiceNote == nil)
    }

    @Test("anything that takes the page away closes the mic at once and keeps the words: the drawer, an entry, the brief")
    func handOffClosesTheMic() async {
        let ear = ScriptedEar()
        let model = model(ear: ear)
        var opened = 0
        model.openDrawer = { opened += 1 }
        model.openBrief = { opened += 1 }
        model.closeVoiceOnHandOff()
        model.talk()
        ear.say(.words(["hold", "that"]))
        await settle { model.heard.count == 2 }
        model.openDrawer?()
        #expect(opened == 1)
        #expect(ear.stops == 1)
        #expect(model.composerMode == .muted)
        #expect(model.draft == "hold that")
        model.talk()
        model.openBrief?()
        #expect(opened == 2)
        #expect(ear.stops == 2)
        #expect(model.composerMode == .muted)
        // nothing listening: the openers only open
        model.openDrawer?()
        #expect(opened == 3)
        #expect(ear.stops == 2)
    }

    @Test("the mic is read again when the app comes back: allowed in settings, or the speech model arrived")
    func rereadsTheFlag() {
        let ear = ScriptedEar()
        ear.canListen = false
        let model = model(ear: ear)
        model.voiceAsked = true
        model.rereadVoice()
        #expect(!model.voice)
        ear.canListen = true
        model.rereadVoice()
        #expect(model.voice)
        model.voiceAsked = false
        model.rereadVoice()
        #expect(!model.voice)
    }

    @Test("a late word from a turn that was closed is dropped")
    func lateWordsDropped() {
        let ear = ScriptedEar()
        let model = model(ear: ear)
        model.talk()
        model.closeVoice()
        model.receive(.words(["ghost"]))
        #expect(model.heard.isEmpty)
        #expect(model.draft.isEmpty)
    }

    @Test("refused: the box types again and says how to turn the mic on; the next try clears the note")
    func refused() async {
        let ear = ScriptedEar()
        let model = model(ear: ear)
        model.talk()
        ear.say(.closed(.refused))
        await settle { model.composerMode == .muted }
        #expect(model.voiceNote == .micOff)
        #expect(model.draft.isEmpty)
        model.talk()
        #expect(model.voiceNote == nil)
        #expect(model.composerMode == .listening)
    }

    @Test("a call before a word: the box says it didn't catch that. With words kept it says nothing")
    func interrupted() async {
        let ear = ScriptedEar()
        let model = model(ear: ear)
        model.talk()
        ear.say(.closed(.interrupted))
        await settle { model.composerMode == .muted }
        #expect(model.voiceNote == .failed)
        model.talk()
        ear.say(.words(["hello"]))
        await settle { model.heard == ["hello"] }
        ear.say(.closed(.interrupted))
        await settle { model.composerMode == .muted }
        #expect(model.voiceNote == nil)
        #expect(model.draft == "hello")
    }

    @Test("the app leaving closes the mic and keeps the words; iOS's own permission prompt covering it does not")
    func sceneLeaves() async {
        #expect(JournalVoice.leaves(inactive: false, asking: false))
        #expect(JournalVoice.leaves(inactive: false, asking: true))
        #expect(JournalVoice.leaves(inactive: true, asking: false))
        #expect(!JournalVoice.leaves(inactive: true, asking: true))
        let ear = ScriptedEar()
        let model = model(ear: ear)
        model.talk()
        ear.isAskingAccess = true
        model.voiceSceneLeft(inactive: true)
        #expect(model.composerMode == .listening)
        ear.isAskingAccess = false
        ear.say(.words(["hold", "that"]))
        await settle { model.heard.count == 2 }
        model.voiceSceneLeft(inactive: true)
        #expect(model.composerMode == .muted)
        #expect(model.draft == "hold that")
        #expect(ear.stops == 1)
        // nothing listening: leaving does nothing
        model.voiceSceneLeft(inactive: false)
        #expect(ear.stops == 1)
    }
}
