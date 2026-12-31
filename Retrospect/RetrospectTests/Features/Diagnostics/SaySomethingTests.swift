import Foundation
@testable import Retrospect
import Testing

/// "what's going on?" (contract 00 §5c): the sheet's states, the words that survive, and the id that stays.
@Suite(.timeLimit(.minutes(1)))
@MainActor
struct SaySomethingTests {
    typealias About = Flows.Note.About

    /// A sender that answers as the test says, and remembers every note.
    private final class Sender: Flows.NoteSending {
        var outcomes: [Flows.NoteOutcome] = []
        var online = true
        var from: Platform.Diagnostics.Screen? = .journal
        private(set) var notes: [Flows.Note] = []
        private(set) var openings = 0

        var isOnline: Bool {
            get async { online }
        }

        func origin() async -> Platform.Diagnostics.Screen? {
            from
        }

        func opened() async {
            openings += 1
        }

        func send(_ note: Flows.Note) async -> Flows.NoteOutcome {
            notes.append(note)
            return outcomes.isEmpty ? .sent : outcomes.removeFirst()
        }
    }

    private let sender = Sender()

    private func model(done: @escaping () -> Void = {}) -> SaySomethingModel {
        SaySomethingModel(sender: sender, done: done)
    }

    // MARK: States

    @Test("empty: nothing to send, the send is off and says why; spaces alone are still empty")
    func empty() async {
        let model = model()
        #expect(model.isEmpty && !model.canSend)
        #expect(SaySomethingSheet.buttonStatus(for: model) == .disabled(reason: SaySomethingCopy.empty))

        model.words = "  \n "
        #expect(model.isEmpty && !model.canSend)
        await model.send()
        #expect(sender.notes.isEmpty)
    }

    @Test("written: the send is lit, and the note carries the trimmed words, the pick and the page they came from")
    func sends() async {
        var finished = 0
        let model = model { finished += 1 }
        await model.opened()
        model.words = "  the brief never played  "
        model.about = .problem
        #expect(SaySomethingSheet.buttonStatus(for: model) == .rest)

        await model.send()

        #expect(sender.notes == [Flows.Note(id: sender.notes[0].id, words: "the brief never played", about: .problem, screen: .journal)])
        #expect(finished == 1)
        #expect(model.words.isEmpty && model.about == nil && model.phase == .editing, "sent: the next opening is a fresh one")
        #expect(sender.openings == 1)
    }

    @Test("the pick is optional: a note with none carries none")
    func pickIsOptional() async {
        let model = model()
        model.words = "love the morning brief"
        await model.send()
        #expect(sender.notes.first?.about == nil)
    }

    @Test("failed: the words are kept, the reason shows, and trying again sends the same note under the same id")
    func failedKeepsWordsAndID() async {
        sender.outcomes = [.failed, .sent]
        var finished = 0
        let model = model { finished += 1 }
        model.words = "an idea: a weekly brief"
        model.about = .idea

        await model.send()
        #expect(model.phase == .failed && model.words == "an idea: a weekly brief" && model.about == .idea)
        #expect(SaySomethingSheet.buttonStatus(for: model) == .error(SaySomethingCopy.failed))
        #expect(model.canSend && finished == 0)

        await model.send()
        #expect(sender.notes.count == 2)
        #expect(sender.notes[0] == sender.notes[1], "the same id, the same words")
        #expect(finished == 1)
    }

    @Test("words changed after a failed try are a different note: they go under a new id, never the old id with other words")
    func changedWordsGetANewID() async {
        sender.outcomes = [.failed, .sent]
        let model = model()
        model.words = "first"
        await model.send()
        model.words = "first, and a little more"
        #expect(model.phase == .editing, "editing clears the reason")

        await model.send()

        #expect(sender.notes.map(\.words) == ["first", "first, and a little more"])
        #expect(sender.notes[0].id != sender.notes[1].id)
    }

    @Test("an id the server already holds with other words is let go: the next press is a new note")
    func takenGetsANewID() async {
        sender.outcomes = [.taken, .sent]
        let model = model()
        model.words = "hello"
        await model.send()
        #expect(model.phase == .failed && model.words == "hello")
        await model.send()
        #expect(sender.notes[0].id != sender.notes[1].id)
    }

    @Test("offline: nothing is lost, the sheet says so, and the same press sends it once the phone is back")
    func offline() async {
        sender.online = false
        sender.outcomes = [.offline, .sent]
        let model = model()
        await model.opened()
        #expect(!model.isOnline)
        model.words = "the journal froze"

        await model.send()
        #expect(model.phase == .offline && model.words == "the journal froze")
        #expect(SaySomethingSheet.buttonStatus(for: model) == .error(SaySomethingCopy.offlineFailed))

        sender.online = true
        await model.send()
        #expect(sender.notes.count == 2 && sender.notes[0].id == sender.notes[1].id)
        #expect(model.words.isEmpty)
    }

    @Test("over 1,000: counted as the door counts, the send is off and says why, and the words are not cut")
    func overTheLimit() async {
        let model = model()
        model.words = String(repeating: "a", count: Flows.Note.mostWords)
        #expect(!model.isOver && model.canSend && model.showsCount)

        model.words += "b"
        #expect(model.isOver && !model.canSend)
        #expect(model.words.count == Flows.Note.mostWords + 1, "nothing is cut behind the person's back")
        #expect(SaySomethingSheet.buttonStatus(for: model) == .disabled(reason: SaySomethingCopy.over))
        await model.send()
        #expect(sender.notes.isEmpty)

        // an emoji is one character and two units: the door's count, not Swift's
        model.words = String(repeating: "😀", count: 501)
        #expect(model.length == 1002 && model.isOver)
        // spaces around the words do not count: the door trims first
        model.words = "  " + String(repeating: "a", count: Flows.Note.mostWords) + "  "
        #expect(!model.isOver)
    }

    @Test("the count shows only near the limit")
    func countShowsNearTheLimit() {
        let model = model()
        model.words = String(repeating: "a", count: SaySomethingModel.countShowsFrom - 1)
        #expect(!model.showsCount)
        model.words += "a"
        #expect(model.showsCount)
        #expect(SaySomethingCopy.count(1012) == "1,012 of 1,000")
    }

    // MARK: The sheet coming and going

    @Test("closing the sheet by accident keeps the words: the same model comes back")
    func wordsSurviveAClose() {
        let coordinator = SaySomethingCoordinator()
        coordinator.attach(sender)
        coordinator.open()
        #expect(coordinator.isPresented)
        coordinator.model?.words = "half a thought"
        coordinator.model?.about = .idea

        coordinator.isPresented = false // pulled down
        coordinator.attach(sender) // the page drew again with the same sender
        coordinator.open()

        #expect(coordinator.model?.words == "half a thought" && coordinator.model?.about == .idea)
    }

    @Test("sent: the sheet closes with a short thanks")
    func sentClosesWithThanks() async {
        let coordinator = SaySomethingCoordinator()
        coordinator.attach(sender)
        coordinator.open()
        coordinator.model?.words = "thank you for this"

        await coordinator.model?.send()

        #expect(!coordinator.isPresented)
        #expect(coordinator.toast?.message == "sent. thank you.")
    }

    @Test("with nobody to send as there is nothing to open, so no row is shown")
    func nothingToOpenSignedOut() {
        let coordinator = SaySomethingCoordinator()
        #expect(!coordinator.canOpen)
        coordinator.open()
        #expect(!coordinator.isPresented)

        coordinator.attach(sender)
        #expect(coordinator.canOpen)
        coordinator.open()
        coordinator.attach(nil) // signed out with the sheet up
        #expect(!coordinator.canOpen && !coordinator.isPresented)
    }

    // MARK: Words

    @Test("every word shown is plain, lowercase and has no em dash")
    func copy() {
        let pages = Platform.Diagnostics.Screen.allCases
        let lines = [
            SaySomethingCopy.title, SaySomethingCopy.lead, SaySomethingCopy.prompt, SaySomethingCopy.aboutLabel, SaySomethingCopy.send,
            SaySomethingCopy.empty, SaySomethingCopy.over, SaySomethingCopy.failed, SaySomethingCopy.offlineFailed, SaySomethingCopy.offline,
            SaySomethingCopy.sent, SaySomethingCopy.rowTitle, SaySomethingCopy.rowSubline, SaySomethingCopy.goesWith(nil),
        ] + About.allCases.map(SaySomethingCopy.title(for:)) + pages.map { SaySomethingCopy.goesWith($0) }
        for line in lines {
            #expect(line == line.lowercased(), "\(line)")
            #expect(!line.contains("\u{2014}") && !line.contains("\u{2013}"), "\(line)")
            #expect(!line.isEmpty)
        }
        #expect(SaySomethingCopy.title == "what's going on?")
        #expect(About.allCases.map(SaySomethingCopy.title(for:)) == ["a problem", "an idea", "something you love"])
        #expect(SaySomethingCopy.goesWith(.journal) == "sent with your words: the page you came from (the journal). nothing else.")
    }

    @Test("the sheet says which page goes with the words")
    func saysThePage() async {
        sender.from = .firstRun
        let model = model()
        #expect(model.origin == nil)
        await model.opened()
        #expect(SaySomethingCopy.goesWith(model.origin).contains("getting started"))
    }
}

/// The live sender: one post to `POST /v2/feedback` per press, the page from the recorder, nothing else of the app's.
@Suite(.timeLimit(.minutes(1)))
@MainActor
struct LiveNoteSenderTests {
    typealias SendFeedback = Backend.Endpoints.SendFeedback

    private let backend = ScriptedBackend()
    private let recorder = Platform.Diagnostics.Recorder(log: Platform.Log.Recorder())
    private let reachability = ManualReachability()

    private var sender: Platform.Diagnostics.LiveNoteSender {
        Platform.Diagnostics.LiveNoteSender(backend: backend, recorder: recorder, reachability: reachability)
    }

    private let note = Flows.Note(
        id: UUID(uuid: (0x0D, 0x9C, 0x7A, 0x52, 0x3B, 0x1E, 0x4F, 0x0A, 0x8A, 0x37, 0x6B, 0x2F, 0x5F, 0x1C, 0x9E, 0x10)),
        words: "  i got to the calendar page and wasn't sure what happens next ", about: .problem, screen: .firstRun
    )

    @Test("a note is posted once, with the contract's body: a lowercase id, trimmed words, the pick and the page")
    func posts() async {
        backend.script(SendFeedback.self, [.success(SendFeedback.Kept())])

        #expect(await sender.send(note) == .sent)

        let sent = backend.sent(SendFeedback.self)
        #expect(sent.count == 1)
        #expect(sent.first?.content.id == "0d9c7a52-3b1e-4f0a-8a37-6b2f5f1c9e10")
        #expect(sent.first?.content.words == "i got to the calendar page and wasn't sure what happens next")
        #expect(sent.first?.content.about == .problem && sent.first?.content.screen == .firstRun)
        #expect(sent.first?.retry == .never && sent.first?.idempotencyKey == nil, "the id is in the body; the person's try again is the retry")
    }

    @Test("a note with no pick and no page leaves both keys out: the door refuses a null")
    func leavesOutWhatIsNotThere() throws {
        let body = SendFeedback.Body(Flows.Note(id: UUID(), words: "hello", about: nil, screen: nil))
        let object = try #require(try JSONSerialization.jsonObject(with: Backend.Coding.encoder.encode(body)) as? [String: Any])
        #expect(Set(object.keys) == ["id", "words"])
    }

    @Test("offline nothing is sent; a refusal is failed; an id held with other words is taken")
    func outcomes() async {
        reachability.set(online: false)
        #expect(await sender.send(note) == .offline)
        #expect(backend.sent.isEmpty)

        reachability.set(online: true)
        backend.script(SendFeedback.self, [
            .failure(Backend.Failure(.offline)), .failure(Backend.Failure(.internal)),
            .failure(Backend.Failure(.rateLimited(retryAfter: nil))), .failure(Backend.Failure(.idempotencyMismatch)),
        ])
        #expect(await sender.send(note) == .offline)
        #expect(await sender.send(note) == .failed)
        #expect(await sender.send(note) == .failed)
        #expect(await sender.send(note) == .taken)
    }

    @Test("the page is the one shown before settings; with none seen it is settings")
    func origin() async {
        #expect(await sender.origin() == .settings)
        await recorder.record(.event(.screenShown(.journal)))
        await recorder.record(.event(.screenShown(.settings)))
        #expect(await sender.origin() == .journal)
        await recorder.detach() // sign-out: the last person's pages are not the next person's
        #expect(await sender.origin() == .settings)
    }

    @Test("opening and sending are recorded by id, and the words never are")
    func records() async throws {
        let database = try Store.LocalDatabase.inMemory()
        await recorder.attach(database)
        backend.script(SendFeedback.self, [.success(SendFeedback.Kept())])
        let live = sender

        await live.opened()
        _ = await live.send(note)

        let rows = try await recorder.rows(in: .events).map(\.payload)
        #expect(try rows == [
            Platform.Diagnostics.Recorder.encode(.event(.controlTapped(.feedbackOpen, on: .settings))),
            Platform.Diagnostics.Recorder.encode(.event(.sheetOpened(.saySomething))),
            Platform.Diagnostics.Recorder.encode(.event(.controlTapped(.feedbackSend, on: .settings))),
        ])
        #expect(rows.allSatisfy { !String(decoding: $0, as: UTF8.self).contains("calendar") })
    }
}
