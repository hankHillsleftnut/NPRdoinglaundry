import Foundation
@testable import Retrospect
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct EntryDrawnModelTests {
    private func drawn(
        start: EntryDrawnModel.Start = .rest,
        delete: @escaping () async -> Flows.Journal.WriteOutcome = { .done },
        onDelete: @escaping () -> Void = {}
    ) -> EntryDrawnModel {
        EntryDrawnModel(claims: SampleTook.claims(for: SampleEntries.hereID), start: start, delete: delete, onDelete: onDelete)
    }

    @Test("the cut has edit only (founder 27 Oct); drawn turns all three on")
    func capabilities() {
        #expect(EntryCapabilities.cut == EntryCapabilities(edit: true, delete: false, took: false))
        #expect(EntryCapabilities.drawn == EntryCapabilities(edit: true, delete: true, took: true))
    }

    @Test("what i took, by where the entry stands (N51-0, N7R-0, N9D-0)")
    func sections() {
        let model = drawn()
        guard case let .claims(claims) = model.section(for: .read) else {
            Issue.record("read shows claims")
            return
        }
        #expect(claims.map(\.words) == ["the monday standup is hard for you", "you feel dread before 9am meetings"])
        #expect(claims.map(\.noted) == [false, true])
        #expect(model.section(for: .sent).line == "retro hasn't read this yet. it will in a minute.")
        #expect(model.section(for: .notSent).line == "nothing yet. retro reads it once it sends.")
        #expect(model.section(for: .waiting).line == "nothing yet. retro reads it once it sends.")
    }

    @Test("not right notes the claim once")
    func notRight() {
        let model = drawn()
        model.notRight("took-monday")
        model.notRight("took-monday")
        model.notRight("took-dread")
        let allNoted = model.claims.allSatisfy(\.noted)
        #expect(allNoted)
        #expect(model.notedCount == 1)
    }

    @Test("edit: the draft starts from the words, save lights only on a real change, cancel keeps the words")
    func edit() {
        let model = drawn()
        let words = "i think it's the 9am standup. i dread it."
        model.beginEdit(from: words)
        #expect(model.edit.editing)
        #expect(!model.canSave(from: words))
        model.edit.draft = "   "
        #expect(!model.canSave(from: words))
        model.edit.draft = "i think it's the 9am standup. i dread it, every monday"
        #expect(model.canSave(from: words))
        model.cancelEdit()
        #expect(model.words(words) == words)
        // words that end in a space or a newline (voice transcripts) don't light save on their own
        model.beginEdit(from: words + "\n")
        #expect(!model.canSave(from: words + "\n"))
        model.cancelEdit()
        model.beginEdit(from: words)
        model.edit.draft = "i dread it, every monday"
        model.save()
        #expect(!model.edit.editing)
        #expect(model.words(words) == "i dread it, every monday")
    }

    @Test("a save goes to the edits owner, and a page reopened on it shows the saved words")
    func saveOutlivesThePage() {
        let edits = EntryEdits()
        let id = SampleEntries.hereID
        let words = "i think it's the 9am standup. i dread it."
        let first = EntryDrawnModel(claims: [], savedWords: edits.saved(for: id), onSave: { edits.save($0, for: id) }, onDelete: {})
        first.beginEdit(from: words)
        first.edit.draft = "i dread it, every monday "
        first.save()
        #expect(edits.saved(for: id) == "i dread it, every monday")
        let reopened = EntryDrawnModel(claims: [], savedWords: edits.saved(for: id), onSave: { edits.save($0, for: id) }, onDelete: {})
        #expect(reopened.words(words) == "i dread it, every monday")
        // an empty save keeps nothing
        reopened.beginEdit(from: words)
        reopened.edit.draft = "  "
        reopened.save()
        #expect(edits.saved(for: id) == "i dread it, every monday")
    }

    @Test("delete: the dialog asks; keep closes it; delete it asks the data, then pops back once, a double tap too")
    func delete() async {
        var pops = 0
        var asked = 0
        let model = drawn(delete: { asked += 1; return .done }, onDelete: { pops += 1 })
        #expect(!model.hidesPageFromVoiceOver)
        model.askDelete()
        #expect(model.showsDelete)
        // the dialog is modal for VoiceOver: the page behind it is hidden while it asks
        #expect(model.hidesPageFromVoiceOver)
        model.keep()
        #expect(!model.showsDelete)
        #expect(!model.hidesPageFromVoiceOver)
        #expect(pops == 0)
        #expect(asked == 0)
        model.askDelete()
        await model.confirmDelete()
        await model.confirmDelete()
        #expect(!model.showsDelete)
        #expect(pops == 1)
        #expect(asked == 1)
        #expect(model.hasDeleted)
        #expect(!model.deleteFailed)
    }

    @Test("the dialog says what a delete removes and what it leaves")
    func dialogWords() {
        #expect(EntryDrawnModel.dialogTitle == "delete this entry?")
        // F265/F279: the founder's second line, under the first: what retro keeps (the brain's tombstone)
        #expect(EntryDrawnModel
            .dialogLine == "this removes it and what retro learned only from it. past briefs and episodes stay as they are. it can't be undone.\nretro will remember you removed this.")
        #expect(EntryDrawnModel.dialogRemembers == "retro will remember you removed this.")
        #expect(EntryDrawnModel.dialogConfirm == "delete it")
    }

    @Test("offline, delete entry asks nothing and says so; a refusal for no connection says the same")
    func deleteOffline() async {
        var asked = 0
        let offline = EntryDrawnModel(claims: [], delete: { asked += 1; return .done }, isOffline: { true }, onDelete: {})
        offline.askDelete()
        #expect(!offline.showsDelete)
        #expect(offline.deleteNote == .offline)
        #expect(asked == 0)

        let dropped = EntryDrawnModel(claims: [], delete: { .failed(Flows.Failure(.network)) }, isOffline: { true }, onDelete: {})
        dropped.askDelete()
        await dropped.confirmDelete()
        #expect(dropped.deleteNote == .offline)
        #expect(!dropped.hasDeleted)

        // the connection went while the door was still working: the request timed out, and the phone is offline
        let left = EntryDrawnModel(claims: [], delete: { .failed(.unreachable) }, isOffline: { true }, onDelete: {})
        left.askDelete()
        await left.confirmDelete()
        #expect(left.deleteNote == .offline)

        // a timeout while online (the door waits for the brain's forget) is "couldn't delete", not "offline"
        let slow = EntryDrawnModel(claims: [], delete: { .failed(.unreachable) }, isOffline: { false }, onDelete: {})
        slow.askDelete()
        await slow.confirmDelete()
        #expect(slow.deleteNote == .failed)
        #expect(!slow.hasDeleted)
    }

    @Test("every delete note counts once more, even the same one again, so VoiceOver reads it each time")
    func deleteNoteIsAnnouncedEachTime() async {
        let offline = EntryDrawnModel(claims: [], isOffline: { true }, onDelete: {})
        #expect(offline.noteCount == 0)
        offline.askDelete()
        #expect(offline.noteCount == 1)
        offline.askDelete()
        #expect(offline.noteCount == 2, "the same offline line again is read again")

        let refused = EntryDrawnModel(claims: [], delete: { .failed(Flows.Failure(.server)) }, onDelete: {})
        refused.askDelete()
        await refused.confirmDelete()
        #expect(refused.deleteNote == .failed)
        #expect(refused.noteCount == 1, "clearing the note is not a new line")
    }

    @Test("while a delete is on its way, delete entry asks nothing again")
    func noSecondAskWhileInFlight() async throws {
        var release: CheckedContinuation<Void, Never>?
        let model = EntryDrawnModel(
            claims: [],
            delete: {
                await withCheckedContinuation { release = $0 }
                return .done
            },
            onDelete: {}
        )
        model.askDelete()
        let confirming = Task { await model.confirmDelete() }
        // the delete has started (and holds its continuation) before delete entry is asked again; the suite's time
        // limit bounds the wait
        while release == nil {
            await Task.yield()
        }
        #expect(model.inFlight)
        model.askDelete()
        #expect(!model.showsDelete)
        let started = try #require(release)
        started.resume()
        await confirming.value
        #expect(model.hasDeleted)
    }

    @Test("a refused delete keeps the page, says so, and can be tried again")
    func deleteRefused() async {
        var pops = 0
        var answers: [Flows.Journal.WriteOutcome] = [.failed(Flows.Failure(.server)), .done]
        let model = drawn(delete: { answers.removeFirst() }, onDelete: { pops += 1 })
        model.askDelete()

        await model.confirmDelete()

        #expect(pops == 0)
        #expect(model.deleteFailed)
        #expect(!model.hasDeleted)
        #expect(!model.inFlight)
        #expect(!model.showsDelete)
        #expect(EntryDrawnModel.deleteFailedLine == "couldn't delete · try again")

        model.askDelete()
        #expect(!model.deleteFailed)
        await model.confirmDelete()

        #expect(pops == 1)
        #expect(model.hasDeleted)
    }

    @Test("a second delete it while one is on its way sends nothing")
    func deleteInFlight() async throws {
        var asked = 0
        var pops = 0
        let model = drawn(
            delete: {
                asked += 1
                try? await Task.sleep(for: .milliseconds(100))
                return .done
            },
            onDelete: { pops += 1 }
        )
        model.askDelete()

        let first = Task { await model.confirmDelete() }
        try await Task.sleep(for: .milliseconds(20))
        #expect(model.inFlight)
        await model.confirmDelete()
        await first.value

        #expect(asked == 1)
        #expect(pops == 1)
        #expect(!model.inFlight)
    }

    @Test("the launcher's start applies once: editing begins from the words; the dialog opens")
    func starts() {
        let editing = drawn(start: .editing)
        editing.applyStart(words: "words")
        #expect(editing.edit.editing)
        #expect(editing.edit.draft == "words")
        editing.edit.draft = "typed"
        editing.applyStart(words: "words")
        #expect(editing.edit.draft == "typed")
        let dialog = drawn(start: .deleteDialog)
        dialog.applyStart(words: "words")
        #expect(dialog.showsDelete)
    }

    @Test("every drawn-* launcher state is registered and drawn; the cut states aren't", arguments: EntryScenario.allCases)
    func launcherStates(scenario: EntryScenario) {
        #expect(ScreenRegistry.all["JR-4"]?.states.contains(scenario.rawValue) == true)
        #expect((scenario.drawnStart != nil) == scenario.rawValue.hasPrefix("drawn-"))
    }
}
