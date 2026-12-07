import Foundation
import Observation
@testable import Retrospect
import Testing

/// P09: the view model's state mapping per scenario, on the sample data through the seam.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct JournalViewModelTests {
    private func model(_ scenario: JournalScenario) async -> JournalViewModel {
        let model = JournalViewModel(data: SampleJournalData(scenario: scenario), today: SampleJournalContent.today)
        if scenario != .loading {
            await model.load()
        }
        return model
    }

    @Test("full: every entry as a message, Retro's words after the ones it answered, and the guess after the last acknowledged one")
    func full() async {
        let model = await model(.full)
        let items = model.thread
        let mine = items.filter {
            if case .mine = $0 {
                return true
            } else {
                return false
            }
        }.count
        #expect(mine == SampleJournalContent.todayEntries.count)
        let breaks = items.filter {
            if case .topicBreak = $0 {
                return true
            } else {
                return false
            }
        }.count
        // the sample's day has one quiet gap over three hours (13:02 → 18:40): one "new topic" line (change 36)
        #expect(breaks == 1)
        let replies = items.filter {
            if case .retro = $0 {
                return true
            } else {
                return false
            }
        }.count
        // change 5: Retro's words follow the messages it has answered; nothing else is in the thread
        #expect(items.count == mine + breaks + replies + 1, "your messages, Retro's words, the topic line and the one guess: no day label")
        if case .guess = items.last {} else {
            Issue.record("the guess sits after the last acknowledged entry")
        }
        #expect(model.briefCard?.state == .rest)
        #expect(model.briefCard?.headline == "today's brief")
        #expect(model.briefCard?.subline == SampleJournalContent.brief.parts[0].text)
        #expect(model.isOnline)
    }

    @Test("day one: no entries, the brief being made by 8:30, no guess")
    func dayOne() async {
        let model = await model(.dayOne)
        #expect(model.thread.isEmpty)
        #expect(model.briefCard?.state == .making(readyBy: "8:30"))
    }

    @Test("brief off draws no card; quiet, error and offline draw theirs")
    func briefSlots() async {
        #expect(await model(.briefOff).briefCard == nil)
        #expect(await model(.briefQuiet).briefCard?.state == .quiet)
        #expect(await model(.briefQuiet).briefCard?.headline == SampleJournalContent.quietLine)
        #expect(await model(.briefError).briefCard?.state == .error(message: "something went wrong on our side."))
        #expect(await model(.offline).isOnline == false)
    }

    @Test("sending, not sent and offline map to the bubble's deliveries")
    func deliveries() async {
        func last(_ scenario: JournalScenario) async -> RMessageBubble.Delivery? {
            let items = await model(scenario).thread
            for item in items.reversed() {
                if case let .mine(entry) = item {
                    return JournalViewModel.delivery(entry)
                }
            }
            return nil
        }
        #expect(await last(.sending) == .sending)
        #expect(await last(.notSent) == .notSent)
        #expect(await last(.offline) == .waiting)
    }

    @Test("an entry shows its date, time and saving state; nothing in the thread replies to it")
    func journalEntries() throws {
        let entry = SampleJournalContent.todayEntries[0]
        let utc = try #require(TimeZone(identifier: "UTC"))
        let time = EntryWords.time(entry.createdAt, in: utc)
        #expect(JournalViewModel.stamp(entry, today: entry.day, in: utc) == "today · \(time)")
        #expect(JournalViewModel.stamp(entry, today: "2099-01-01", in: utc).hasSuffix(" · \(time)"))
        #expect(!JournalViewModel.stamp(entry, today: "2099-01-01", in: utc).hasPrefix("today"))
        #expect(RJournalEntry.status(.sent) == "saved")
        #expect(RJournalEntry.status(.sending) == "saving…")
        #expect(RJournalEntry.status(.waiting) == "waiting to send")
        #expect(RJournalEntry.status(.notSent) == "not sent · tap to retry")
    }

    @Test("an entry folds only when its rendered height passes five lines; the control's words")
    func journalEntryCollapse() {
        #expect(RJournalEntry.collapsedLines == 5)
        // 5 lines of 22pt: exactly fitting is not truncated, one more line is
        #expect(!RJournalEntry.isTruncated(fullHeight: 110, clampedHeight: 110))
        #expect(!RJournalEntry.isTruncated(fullHeight: 40, clampedHeight: 40))
        #expect(RJournalEntry.isTruncated(fullHeight: 132, clampedHeight: 110))
        // before anything is measured, nothing folds
        #expect(!RJournalEntry.isTruncated(fullHeight: 0, clampedHeight: 0))
        #expect(RJournalEntry.toggleWord(expanded: false) == "more")
        #expect(RJournalEntry.toggleWord(expanded: true) == "less")
    }

    @Test("a completed entry reaching the thread is named, so the page can bring it into view")
    func arrival() async {
        let model = await model(.full)
        #expect(model.arrival == nil)
        await model.send("the end of today")
        // change 5: Retro's words may follow it; the message you sent is the last of yours, below the guess
        let lastMine = model.thread.last { if case .mine = $0 { true } else { false } }
        guard case let .mine(entry) = lastMine, model.thread.last?.id == entry.id || model.thread.last?.id == "retro-\(entry.id)" else {
            Issue.record("the journal you completed ends the thread, below the guess")
            return
        }
        #expect(entry.text == "the end of today")
        #expect(model.arrival == entry.id)
        #expect(model.thread.contains {
            if case .guess = $0 {
                true
            } else {
                false
            }
        }, "the guess stays, above it")
    }

    @Test("the writing page opens on its own, not on a keystroke, and stays open when emptied (J2)")
    func writing() async {
        let model = await model(.full)
        #expect(!model.isWriting)
        model.draft = "today was"
        #expect(!model.isWriting, "typing doesn't take over the screen")
        model.pageOpen = true
        #expect(model.isWriting)
        model.draft = ""
        #expect(model.isWriting, "deleting back to empty keeps the page")
        model.composerMode = .listening
        #expect(!model.isWriting)
        #expect(model.writingHeading.hasPrefix("today · "))
    }

    @Test("done closes the page; discard closes it at once when empty, and asks first when there are words (J3)")
    func doneAndDiscard() async {
        let model = await model(.full)
        model.pageOpen = true
        model.draft = "the canal"
        await model.send("the canal")
        #expect(!model.pageOpen)

        model.pageOpen = true
        model.askDiscard()
        #expect(!model.pageOpen, "an empty page just closes")
        #expect(!model.confirmingDiscard)

        model.pageOpen = true
        model.draft = "half a thought"
        model.askDiscard()
        #expect(model.confirmingDiscard, "words are never thrown away unasked")
        #expect(model.pageOpen)
        #expect(model.draft == "half a thought")
        model.discard()
        #expect(!model.confirmingDiscard)
        #expect(!model.pageOpen)
        #expect(model.draft.isEmpty)
    }

    @Test("a line carried from another page (O2 B) leaves the journal's own unfinished words alone")
    func aCarriedLineKeepsTheDraft() async {
        let model = await model(.full)
        model.draft = "half a thought"
        await model.send("from the goals page", keepsDraft: true)
        #expect(model.draft == "half a thought")
    }

    @Test("the unfinished words survive an app kill, and go on done or discard (J3)")
    func draftKept() async {
        let store = MemoryDraftStore()
        let first = await model(.full)
        first.drafts = store
        await first.restoreDraft()
        first.draft = "walked home by the"
        first.noteDraft()
        await first.draftWritten()
        #expect(await store.journalDraft() == "walked home by the")

        // the app is killed: a new page reads them back into the bar, closed
        let second = await model(.full)
        second.drafts = store
        await second.restoreDraft()
        #expect(second.draft == "walked home by the")
        #expect(!second.isWriting)

        await second.send(second.draft)
        await second.draftWritten()
        #expect(await store.journalDraft() == nil, "done forgets the draft")

        second.draft = "another"
        second.keepDraftNow()
        await second.draftWritten()
        #expect(await store.journalDraft() == "another")
        second.discard()
        await second.draftWritten()
        #expect(await store.journalDraft() == nil, "discard forgets the draft")
    }

    @Test("a kept draft never overwrites words already in the box, and an empty box never wipes it before it's read")
    func draftRestoreOrder() async {
        let store = MemoryDraftStore()
        await store.keepJournalDraft("kept words")
        let model = await model(.full)
        model.drafts = store
        model.noteDraft()
        await model.draftWritten()
        #expect(await store.journalDraft() == "kept words")
        model.draft = "typed first"
        await model.restoreDraft()
        #expect(model.draft == "typed first")
    }

    @Test("loading stays loading; a failed load carries the failure")
    func loadingAndError() async {
        let loading = await model(.loading)
        #expect(loading.isLoading)
        let failed = await model(.errorNetwork)
        #expect(failed.failure?.kind == .network)
        #expect(failed.thread.isEmpty)
        #expect(failed.loadAttempts == 1)
    }

    @Test("a send lands: the new entry is sent, and it is the one this session watched")
    func sendLands() async {
        let model = await model(.full)
        await model.send("walked the long way home by the canal. felt lighter after.")
        #expect(model.landed != nil)
        #expect(model.draft.isEmpty)
    }

    @Test("the day label is today for the person's day, else the date")
    func dayLabels() {
        #expect(JournalViewModel.dateLabel("2026-10-20") == "tue 20 oct")
    }

    @Test("scrolling keeps the journal title large while the brief still collapses")
    func titleNeverCollapses() async {
        let model = await model(.full)
        for distance: CGFloat in [0, RDimension.space2, RDimension.space2 + 1, RDimension.blurJournalTopBand] {
            model.collapsed = JournalViewModel.collapsed(distanceToBottom: distance)
            #expect(!model.titleCollapsed)
        }
        #expect(model.collapsed, "the brief card still collapses")
    }

    @Test("the collapse happens past 8pt from the bottom, and the top band grows to 80")
    func scroll() {
        #expect(!JournalViewModel.collapsed(distanceToBottom: 8))
        #expect(JournalViewModel.collapsed(distanceToBottom: 9))
        #expect(JournalViewModel.topBand(steps: 0) == 0)
        #expect(JournalViewModel.topBand(steps: 5) == 40)
        #expect(JournalViewModel.topBand(steps: 50) == RDimension.blurJournalTopBand)
    }

    @Test("a long note passes through with only its ends trimmed and failure restores every character")
    func longNotePassThrough() async {
        let data = ScriptedJournalData(entries: [])
        let model = JournalViewModel(data: data, today: SampleJournalContent.today)
        let inner = Array(repeating: "words", count: 4200).joined(separator: " \t\n")
        let original = "  \n" + inner + "\n  "
        await model.send(original)
        #expect(data.sent == [inner])
        data.sendOutcome = .failed(Flows.Failure(.unknown))
        await model.send(original)
        #expect(model.draft == original)
    }

    @Test("long cards and short bubbles share the entry delivery mapping")
    func longNoteDeliveries() {
        let deliveries: [Flows.Journal.Entry.Delivery] = [.sent, .sending, .waiting, .failed(Flows.Failure(.unknown))]
        let expected: [RMessageBubble.Delivery] = [.sent, .sending, .waiting, .notSent]
        for (delivery, expected) in zip(deliveries, expected) {
            let short = Flows.Journal.Entry(
                local: "short", kind: .typed, text: "word", createdAt: .distantPast,
                day: SampleJournalContent.today, delivery: delivery
            )
            let long = Flows.Journal.Entry(
                local: "long", kind: .typed, text: Array(repeating: "words", count: 4200).joined(separator: " "),
                createdAt: .distantPast, day: SampleJournalContent.today, delivery: delivery
            )
            #expect(RLongText.isLong(long.text))
            #expect(JournalViewModel.delivery(long) == expected)
            #expect(JournalViewModel.delivery(long) == JournalViewModel.delivery(short))
        }
    }

    // MARK: - Landing, watched

    @Test("a send that returns at once, as the outbox does, lands when the data later says sent: once")
    func landsWhenSentLater() async {
        let data = ScriptedJournalData(entries: SampleJournalContent.todayEntries)
        let model = JournalViewModel(data: data, today: SampleJournalContent.today)
        await model.load()
        model.noteDeliveries()
        #expect(model.landed == nil, "a thread loaded already sent never lands")

        await model.send("walked the long way home")
        #expect(model.landed == nil, "saved on the phone, not sent yet")
        let id = data.lastID
        data.set(.sending, for: id)
        model.noteDeliveries()
        #expect(model.landed == nil)

        data.set(.sent, for: id)
        model.noteDeliveries()
        #expect(model.landed == id)
    }

    @Test("a watched entry lands once")
    func landsOnce() async {
        let data = ScriptedJournalData(entries: [])
        let model = JournalViewModel(data: data, today: SampleJournalContent.today)
        await model.load()
        await model.send("one")
        let first = data.lastID
        data.set(.sent, for: first)
        model.noteDeliveries()
        #expect(model.landed == first)

        await model.send("two")
        let second = data.lastID
        data.set(.waiting, for: first)
        data.set(.sent, for: first)
        model.noteDeliveries()
        #expect(model.landed == first, "the first is no longer watched; the second hasn't sent")
        data.set(.sent, for: second)
        model.noteDeliveries()
        #expect(model.landed == second)
    }

    @Test("a retry that later sends lands too")
    func retryLands() async {
        let failed = Flows.Journal.Entry(
            local: "00000000-0000-4000-8000-000000009001", kind: .typed, text: "late one",
            createdAt: Date(timeIntervalSince1970: 1_792_569_000), day: SampleJournalContent.today,
            delivery: .failed(SampleJournalContent.networkFailure)
        )
        let data = ScriptedJournalData(entries: [failed])
        let model = JournalViewModel(data: data, today: SampleJournalContent.today)
        await model.load()

        await model.retry(failed)
        #expect(model.landed == nil)
        data.set(.sent, for: failed.id)
        model.noteDeliveries()
        #expect(model.landed == failed.id)
    }

    @Test("empty words are not sent and the draft stays")
    func emptyIsNotSent() async {
        let data = ScriptedJournalData(entries: [])
        let model = JournalViewModel(data: data, today: SampleJournalContent.today)
        await model.load()
        model.draft = "  \n "
        await model.send("  \n ")
        #expect(data.sent.isEmpty)
        #expect(model.draft == "  \n ")
    }

    @Test("a send that saved nothing gives the words back and is announced; the next good send clears it")
    func failedSendRestoresTheDraft() async {
        let data = ScriptedJournalData(entries: [])
        let model = JournalViewModel(data: data, today: SampleJournalContent.today)
        await model.load()
        data.sendOutcome = .failed(Flows.Failure(.unknown))
        model.draft = "my words"

        await model.send("my words")

        #expect(model.draft == "my words")
        #expect(model.sendFailure != nil)
        #expect(model.sendFailures == 1)
        #expect(data.sent.isEmpty)

        data.sendOutcome = nil
        await model.send("my words")
        #expect(model.sendFailure == nil)
        #expect(model.draft.isEmpty)
    }

    @Test("a row that arrives after send returns, as the live store's does, still lands: once, haptic and announcement follow")
    func landsWhenTheRowArrivesLater() async {
        let data = ScriptedJournalData(entries: SampleJournalContent.todayEntries)
        data.holdsRows = true
        let model = JournalViewModel(data: data, today: SampleJournalContent.today)
        await model.load()

        await model.send("walked the long way home")
        model.noteDeliveries()
        #expect(model.landed == nil, "no row yet")

        data.deliverHeldRows()
        model.noteDeliveries()
        let id = data.lastID
        #expect(model.landed == nil, "the row is waiting, not sent")

        data.set(.sending, for: id)
        model.noteDeliveries()
        data.set(.sent, for: id)
        model.noteDeliveries()
        #expect(model.landed == id, "the entry this session sent lands when it turns sent")

        // it stops being watched: a second look, or the row going round again, never lands it twice
        data.set(.waiting, for: id)
        data.set(.sent, for: id)
        model.noteDeliveries()
        await model.send("another")
        data.deliverHeldRows()
        let second = data.lastID
        model.noteDeliveries()
        #expect(model.landed == id, "the second send hasn't sent yet")
        data.set(.sent, for: second)
        model.noteDeliveries()
        #expect(model.landed == second)
    }

    @Test("a row that was already in the thread is never mistaken for the new send, even with the same words")
    func sameWordsAlreadyThere() async {
        let data = ScriptedJournalData(entries: [])
        let model = JournalViewModel(data: data, today: SampleJournalContent.today)
        await model.load()
        data.holdsRows = true
        await model.send("same")
        data.deliverHeldRows()
        let first = data.lastID
        data.set(.sent, for: first)
        model.noteDeliveries()
        #expect(model.landed == first)

        await model.send("same")
        model.noteDeliveries()
        #expect(model.landed == first, "the old row is not the new send")
        data.deliverHeldRows()
        let second = data.lastID
        data.set(.sent, for: second)
        model.noteDeliveries()
        #expect(model.landed == second)
    }

    @Test("a send that fails while new words were typed keeps both: the failed words, then the new ones")
    func failedSendKeepsNewWords() async {
        let data = ScriptedJournalData(entries: [])
        let model = JournalViewModel(data: data, today: SampleJournalContent.today)
        await model.load()
        data.sendOutcome = .failed(Flows.Failure(.unknown))
        data.whileSending = { model.draft = "and then the rain" }

        await model.send("walked home")

        #expect(model.draft == "walked home and then the rain")
        #expect(model.sendFailures == 1)
        #expect(JournalViewModel.restored(failed: "walked home", typed: "") == "walked home")
        #expect(JournalViewModel.restored(failed: "  ", typed: "new") == "new")
    }

    @Test("a failed load with no message shows and announces the same fallback words")
    func failedLoadAnnouncesTheFallback() async {
        let data = ScriptedJournalData(entries: [])
        let model = JournalViewModel(data: data, today: SampleJournalContent.today)
        data.loadFailure = Flows.Failure(.network)
        await model.load()
        #expect(model.failure?.message == nil)
        #expect(model.failureLine == "retro couldn't be reached. try again.")
        #expect(model.failureLine == JournalViewModel.loadFailureLine)
        #expect(model.loadAttempts == 1)
    }

    // MARK: - No dead controls

    @Test("the menu offers copy only until the entry page is wired; then open this entry too")
    func menuHasNoDeadRows() {
        let data = ScriptedJournalData(entries: SampleJournalContent.todayEntries)
        let model = JournalViewModel(data: data, today: SampleJournalContent.today)
        let entry = SampleJournalContent.todayEntries[0]
        #expect(model.menu(for: entry).map(\.id) == ["copy"])
        var opened: String?
        model.openEntry = { opened = $0.id }
        let rows = model.menu(for: entry)
        #expect(rows.map(\.id) == ["copy", "open"])
        rows[1].action()
        #expect(opened == entry.id)
    }

    @Test("the live page's composer has no mic unless the host turns it on")
    func noMicByDefault() {
        let model = JournalViewModel(data: ScriptedJournalData(entries: []), today: SampleJournalContent.today)
        #expect(model.voice == false)
        #expect(JournalPageContainer(today: SampleJournalContent.today).voice == false)
    }

    // MARK: - A guess answer

    @Test("an answer that fails is kept for the page's error haptic and announcement; recorded and queued are not failures")
    func answerOutcomes() async {
        let guess = SampleJournalContent.guess(.offered)
        let data = ScriptedJournalData(entries: [])
        let model = JournalViewModel(data: data, today: SampleJournalContent.today)

        data.outcome = .failed(SampleJournalContent.networkFailure)
        await model.answer(guess, .yes)
        #expect(model.answerFailure == SampleJournalContent.networkFailure)
        #expect(model.answerFailures == 1)

        await model.answer(guess, .no)
        #expect(model.answerFailures == 2)

        data.outcome = .queued
        await model.answer(guess, .yes)
        #expect(model.answerFailure == nil)

        data.outcome = .failed(SampleJournalContent.networkFailure)
        await model.answer(guess, .yes)
        data.outcome = .recorded(.confirmed)
        await model.answer(guess, .yes)
        #expect(model.answerFailure == nil)
        #expect(model.answerFailures == 3)
    }

    // MARK: - The thread

    @Test("a declined guess stays in the thread for the session; an expired one does not")
    func declinedStays() {
        let entry = SampleJournalContent.todayEntries[0]
        func hasGuess(_ status: Flows.Journal.Guess.Status) -> Bool {
            JournalViewModel.items(
                entries: [entry], acknowledgement: { _ in "got it." }, guess: SampleJournalContent.guess(status)
            ).contains {
                if case .guess = $0 {
                    true
                } else {
                    false
                }
            }
        }
        #expect(hasGuess(.offered))
        #expect(hasGuess(.confirmed))
        #expect(hasGuess(.declined))
        #expect(!hasGuess(.expired))
        #expect(!hasGuess(.unknown))
        #expect(JournalViewModel.phase(SampleJournalContent.guess(.declined)) == .declined)
        #expect(JournalViewModel.phase(SampleJournalContent.guess(.confirmed)) == .confirmed)
        #expect(JournalViewModel.phase(SampleJournalContent.guess(.offered)) == .offered)
    }

    @Test("no acknowledgement yet, no guess (it comes after an acknowledged entry)")
    func noGuessWithoutAcknowledgement() {
        let items = JournalViewModel.items(
            entries: [SampleJournalContent.todayEntries[0]], acknowledgement: { _ in nil },
            guess: SampleJournalContent.guess(.offered)
        )
        #expect(!items.contains {
            if case .guess = $0 {
                true
            } else {
                false
            }
        })
    }

    @Test("days: entries stay in order with no label between them; each carries its own date")
    func multipleDays() {
        func entry(_ id: String, _ day: String) -> Flows.Journal.Entry {
            Flows.Journal.Entry(local: id, kind: .typed, text: id, createdAt: Date(timeIntervalSince1970: 0), day: day, delivery: .sent)
        }
        let items = JournalViewModel.items(
            entries: [entry("a", "2026-10-20"), entry("b", "2026-10-20"), entry("c", "2026-10-21")],
            acknowledgement: { _ in nil }, guess: nil
        )
        #expect(items.map(\.id) == ["a", "b", "c"])
    }

    @Test("the guess card says 'thing' for one and 'things' for the rest")
    func sourceLine() {
        #expect(JournalViewModel.sourceLine(count: 1) == "from 1 thing")
        #expect(JournalViewModel.sourceLine(count: 2) == "from 2 things")
        #expect(JournalViewModel.sourceLine(count: 0) == "from what you've said")
    }

    // MARK: - The brief card

    @Test("while the brief is loading nothing is claimed; failed shows offline or the error")
    func briefLoadingAndFailed() {
        let today = SampleJournalContent.today
        #expect(JournalViewModel.briefCard(.loading, today: today, online: true) == nil)
        #expect(JournalViewModel.briefCard(.failed(SampleJournalContent.serverFailure), today: today, online: false)?.state == .offline)
        #expect(
            JournalViewModel.briefCard(.failed(SampleJournalContent.serverFailure), today: today, online: true)?.state
                == .error(message: "something went wrong on our side.")
        )
    }

    @Test("a malformed day stays as it is; the length rounds to the nearest minute, at least one")
    func labelsAndLength() {
        #expect(JournalViewModel.dateLabel("not a day") == "not a day")
        func brief(seconds: Double) -> Flows.Journal.Brief {
            let base = SampleJournalContent.brief
            return Flows.Journal.Brief(
                id: base.id, date: base.date, kind: base.kind, parts: base.parts,
                audio: .init(url: URL(fileURLWithPath: "/a.m4a"), expiresAt: Date(), durationSeconds: seconds),
                createdAt: base.createdAt
            )
        }
        #expect(JournalViewModel.length(brief(seconds: 89)) == "1 min")
        #expect(JournalViewModel.length(brief(seconds: 90)) == "2 min")
        #expect(JournalViewModel.length(brief(seconds: 10)) == "1 min")
        #expect(JournalViewModel.length(brief(seconds: 0)) == nil)
    }

    @Test("load happens once per model; try again loads again")
    func loadsOnce() async {
        let data = ScriptedJournalData(entries: [])
        let model = JournalViewModel(data: data, today: SampleJournalContent.today)
        await model.loadIfNeeded()
        await model.loadIfNeeded()
        #expect(data.loads == 1)
        await model.load()
        #expect(data.loads == 2)
    }
}

/// C26.1: the brief card's play plays today's brief through the one player.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct JournalBriefPlayTests {
    typealias Journal = Flows.Journal

    /// Today's brief with audio: three parts, the last with no start yet.
    static let brief: Journal.Brief = {
        let base = SampleJournalContent.brief
        let parts = [
            Journal.Brief.Part(text: "first", why: nil, sources: [], startSeconds: 0),
            Journal.Brief.Part(text: "second", why: nil, sources: [], startSeconds: 41.5),
            Journal.Brief.Part(text: "third", why: nil, sources: [], startSeconds: nil),
        ]
        return Journal.Brief(
            id: "brief-c261", date: base.date, kind: .brief, parts: parts,
            audio: .init(url: URL(fileURLWithPath: "/brief.m4a"), expiresAt: Date(timeIntervalSince1970: 1_792_600_000), durationSeconds: 126),
            createdAt: base.createdAt
        )
    }()

    private func setUp(brief: Journal.Brief = Self.brief, withPlayer: Bool = true) -> (JournalViewModel, ScriptedPlayback?) {
        let playback = withPlayer ? ScriptedPlayback() : nil
        let data = ScriptedJournalData(entries: [])
        data.brief = .loaded(.ready(brief))
        let model = JournalViewModel(data: data, today: SampleJournalContent.today)
        model.playback = playback
        return (model, playback)
    }

    @Test("the play loads today's brief into the player once, with its parts and length, then plays it; no sheet")
    func playLoadsAndPlays() async throws {
        let (model, playback) = setUp()
        let player = try #require(playback)
        await model.play()
        #expect(player.loads.count == 1)
        let item = try #require(player.loads.first)
        #expect(item.id == Self.brief.id)
        #expect(item.kind == .brief)
        #expect(item.title == "today's brief")
        #expect(item.parts.map(\.text) == ["first", "second", "third"])
        #expect(item.parts.map(\.startSeconds) == [0, 41.5, 41.5], "a part with no start starts where the one before it did")
        #expect(item.parts.map(\.id) == [0, 1, 2])
        #expect(item.durationSeconds == 126)
        #expect(player.plays == 1)
        #expect(model.playerShown == false)
    }

    @Test("the ring turns from the tap until the player plays, then the card rests")
    func ringUntilPlaying() async throws {
        let (model, playback) = setUp()
        let player = try #require(playback)
        #expect(model.briefCard?.state == .rest)
        await model.play()
        #expect(model.briefCard?.state == .starting, "loaded and asked to play, the player hasn't answered yet")
        player.state = .buffering
        model.notePlayback()
        #expect(model.briefCard?.state == .starting)
        player.state = .playing
        model.notePlayback()
        #expect(model.briefCard?.state == .rest)
        player.state = .paused
        model.notePlayback()
        #expect(model.briefCard?.state == .rest)
    }

    @Test("the card's state from the player: the ring while it buffers, at rest when it plays, pauses or gives up")
    func playStateMapping() {
        #expect(JournalViewModel.playState(starting: false, player: .buffering) == .starting)
        #expect(JournalViewModel.playState(starting: false, player: .playing) == .rest)
        #expect(JournalViewModel.playState(starting: false, player: .paused) == .rest)
        #expect(JournalViewModel.playState(starting: true, player: .paused) == .starting)
        #expect(JournalViewModel.playState(starting: true, player: nil) == .starting)
        for state: Flows.PlaybackState in [.playing, .failed(Flows.Failure(.unknown)), .offline, .idle, .ended] {
            #expect(JournalViewModel.playState(starting: true, player: state) == .rest, "never stuck on the ring: \(state)")
        }
    }

    @Test("a tap while it plays pauses, another resumes; the same brief is never loaded again")
    func toggles() async throws {
        let (model, playback) = setUp()
        let player = try #require(playback)
        await model.play()
        player.state = .playing
        model.notePlayback()

        await model.play()
        #expect(player.pauses == 1)
        #expect(player.plays == 1)
        player.state = .paused
        model.notePlayback()

        await model.play()
        #expect(player.plays == 2)
        #expect(player.loads.count == 1)
        #expect(model.playerShown == false)
    }

    @Test("another item in the player is replaced by today's brief")
    func replacesAnotherItem() async throws {
        let (model, playback) = setUp()
        let player = try #require(playback)
        player.item = Flows.PlaybackItem(id: "episode-1", kind: .episode, title: "an episode", parts: [], durationSeconds: nil)
        player.state = .playing
        #expect(model.briefCard?.state == .rest, "someone else's sound is not this card's")
        await model.play()
        #expect(player.loads.map(\.id) == [Self.brief.id])
        #expect(player.pauses == 0)
    }

    @Test("a load that ends offline or failed rests the card and opens the sheet on the brief's words")
    func gaveUpOpensTheSheet() async throws {
        for outcome: Flows.PlaybackState in [.offline, .failed(Flows.Failure(.unknown))] {
            let (model, playback) = setUp()
            let player = try #require(playback)
            player.afterLoad = outcome
            await model.play()
            #expect(model.playerShown, "\(outcome)")
            #expect(model.briefSheet?.itemID == Self.brief.id, "\(outcome)")
            #expect(model.briefSheet?.parts.map(\.title) == ["first", "second", "third"], "the words show even when the sound failed")
            #expect(model.briefCard?.state == .rest)
            #expect(player.plays == 0)
        }
    }

    @Test("a start that fails after the tap rests the card and opens the sheet on the brief's words")
    func failsWhileStarting() async throws {
        let (model, playback) = setUp()
        let player = try #require(playback)
        await model.play()
        player.state = .buffering
        model.notePlayback()
        player.state = .failed(Flows.Failure(.network))
        model.notePlayback()
        #expect(model.briefCard?.state == .rest)
        #expect(model.playerShown)
        #expect(model.briefSheet?.parts.count == 3)
    }

    @Test("a failed try is tried again on the next tap (nothing of it is loaded)")
    func failedTriesAgain() async throws {
        let (model, playback) = setUp()
        let player = try #require(playback)
        player.afterLoad = .offline
        await model.play()
        model.closeBrief()
        player.afterLoad = .paused
        await model.play()
        #expect(player.loads.count == 2)
        #expect(player.plays == 1)
    }

    @Test("a brief with no audio opens the sheet at once with nothing loaded; with no player there is no sheet and no dead control")
    func noSoundOpensTheSheet() async throws {
        let quiet = Journal.Brief(
            id: Self.brief.id, date: Self.brief.date, kind: .brief, parts: Self.brief.parts, audio: nil, createdAt: Self.brief.createdAt
        )
        let (silent, playback) = setUp(brief: quiet)
        await silent.play()
        #expect(silent.playerShown)
        #expect(silent.briefSheet?.parts.count == 3)
        #expect(try #require(playback).loads.isEmpty)

        let (sample, _) = setUp(withPlayer: false)
        await sample.play()
        #expect(sample.playerShown == false)
        #expect(sample.briefSheet == nil)
        #expect(sample.briefCard?.state == .rest)
    }

    @Test("the card's body loads the brief without starting it, and raises the sheet on that brief; collapsing closes both")
    func bodyOpensTheSheet() async throws {
        let (model, playback) = setUp()
        let player = try #require(playback)

        await model.open()

        #expect(player.loads.count == 1)
        #expect(player.plays == 0, "a tap on the body never starts the sound")
        #expect(model.playerShown)
        #expect(model.briefSheet?.itemID == Self.brief.id)
        #expect(model.briefSheet?.parts.count == Self.brief.parts.count)

        model.briefSheet?.collapse()

        #expect(model.playerShown == false)
        #expect(model.briefSheet == nil)
    }

    @Test("the body after a play raises the sheet over the same item: no second load, the sound keeps playing")
    func bodyWhilePlaying() async throws {
        let (model, playback) = setUp()
        let player = try #require(playback)
        await model.play()
        player.state = .playing
        model.notePlayback()

        await model.open()

        #expect(player.loads.count == 1)
        #expect(player.plays == 1)
        #expect(player.pauses == 0)
        #expect(player.state == .playing)
        #expect(model.briefSheet?.itemID == Self.brief.id)
        #expect(model.playerShown)
    }

    @Test("the player's parts carry the same titles as the sheet's words")
    func partTitlesAgree() throws {
        let audio = try #require(Self.brief.audio)
        let item = JournalViewModel.item(for: Self.brief, audio: audio)

        guard case let .brief(parts) = BriefSheetContent(brief: Self.brief).kind else {
            Issue.record("expected a brief")
            return
        }
        #expect(item.parts.map(\.title) == parts.map { Optional($0.title) })
        #expect(item.parts.map(\.title) == ["first", "second", "third"])
    }

    @Test("the old text sheet is gone from the page's source")
    func oldSheetIsGone() throws {
        let page = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Retrospect/Features/Journal/JournalPage/JournalPage.swift")
        let source = try String(contentsOf: page, encoding: .utf8)
        #expect(source.contains("struct JournalPage"), "the walk really read the page")
        #expect(!source.contains("journal.player.close"))
        #expect(!source.contains("\"today's brief\""))
    }

    @Test("a call or the headphones out while it starts: the ring stops, and nothing resumes it but a tap")
    func stopsByItselfWhileStarting() async throws {
        let (model, playback) = setUp()
        let player = try #require(playback)
        await model.play()
        player.state = .buffering
        model.notePlayback()
        player.state = .paused
        model.notePlayback()
        #expect(model.briefCard?.state == .rest)
        #expect(model.playerShown == false)
        #expect(player.plays == 1, "never started again by itself")
    }

    @Test("a second tap while it loads stops it: the brief is not started when the load lands")
    func secondTapWhileLoading() async throws {
        let (model, playback) = setUp()
        let player = try #require(playback)
        player.holdsLoad = true
        let first = Task { await model.play() }
        while !player.isHolding {
            await Task.yield()
        }
        #expect(model.briefCard?.state == .starting)
        await model.play()
        #expect(player.pauses == 1)
        player.finishLoad()
        await first.value
        #expect(player.plays == 0)
        #expect(model.briefCard?.state == .rest)
        #expect(player.loads.count == 1)
    }

    @Test("sign-out during the load (the player unloaded): the ring stops and no sheet opens")
    func unloadedWhileLoading() async throws {
        let (model, playback) = setUp()
        let player = try #require(playback)
        player.afterLoad = .idle
        player.clearsItemOnLoad = true
        await model.play()
        #expect(model.starting == nil)
        #expect(model.briefCard?.state == .rest)
        #expect(player.plays == 0)
        #expect(model.playerShown == false)
    }

    @Test("after sign-out the page keeps no player: the model holds it weakly, and the play opens nothing")
    func noStalePlayer() async {
        let data = ScriptedJournalData(entries: [])
        data.brief = .loaded(.ready(Self.brief))
        let model = JournalViewModel(data: data, today: SampleJournalContent.today)
        var player: ScriptedPlayback? = ScriptedPlayback()
        model.playback = player
        #expect(model.playback != nil)
        player = nil
        #expect(model.playback == nil)
        await model.play()
        #expect(model.playerShown == false, "no player, no sheet")
        #expect(model.briefSheet == nil)
    }
}

/// A player that answers like the live one: `load` sets the item, buffers, then rests paused (or ends
/// offline, failed, or unloaded); the test moves the state on, as the engine's events would.
@MainActor
@Observable
final class ScriptedPlayback: Flows.Playback {
    var item: Flows.PlaybackItem?
    var state: Flows.PlaybackState = .idle
    var position: Double = 0
    var duration: Double?
    var buffered: Double? {
        nil
    }

    var currentPart: Int? {
        nil
    }

    var rate: Double = 1
    @ObservationIgnored var afterLoad: Flows.PlaybackState = .paused
    /// Like an unload (sign-out) landing during the load.
    @ObservationIgnored var clearsItemOnLoad = false
    @ObservationIgnored var holdsLoad = false
    @ObservationIgnored private var gate: CheckedContinuation<Void, Never>?
    @ObservationIgnored private(set) var loads: [Flows.PlaybackItem] = []
    @ObservationIgnored private(set) var plays = 0
    @ObservationIgnored private(set) var pauses = 0

    var isHolding: Bool {
        gate != nil
    }

    func load(_ item: Flows.PlaybackItem) async {
        loads.append(item)
        self.item = item
        state = .buffering
        if holdsLoad {
            await withCheckedContinuation { gate = $0 }
        }
        if clearsItemOnLoad {
            self.item = nil
        }
        state = afterLoad
    }

    func finishLoad() {
        gate?.resume()
        gate = nil
    }

    func play() {
        plays += 1
    }

    func pause() {
        pauses += 1
        if state == .playing || state == .buffering {
            state = .paused
        }
    }

    func seek(to seconds: Double) {
        seeks.append(seconds)
        position = seconds
    }

    @ObservationIgnored private(set) var seeks: [Double] = []

    func skip(by seconds: Double) {
        position += seconds
    }
}

/// A journal data source that answers like the live one will: `send` saves at once (`.waiting`)
/// and returns; the test moves the delivery on.
@MainActor
@Observable
final class ScriptedJournalData: Flows.JournalData {
    typealias Journal = Flows.Journal

    private(set) var today: Flows.Loadable<[Journal.Entry]>
    var brief: Flows.Loadable<Journal.BriefSlot> = .loaded(.off)
    private(set) var guesses: [Journal.Guess] = []
    private(set) var isOnline = true
    @ObservationIgnored var sendOutcome: Journal.WriteOutcome?
    @ObservationIgnored var outcome: Journal.GuessOutcome = .recorded(.confirmed)
    @ObservationIgnored private(set) var loads = 0
    @ObservationIgnored private(set) var sent: [String] = []
    @ObservationIgnored private(set) var lastID = ""
    /// Like the live store: a sent row shows up only later (`deliverHeldRows`), after `send` returned.
    @ObservationIgnored var holdsRows = false
    @ObservationIgnored private var held: [Journal.Entry] = []
    /// Runs while the send is on its way (the person typing meanwhile).
    @ObservationIgnored var whileSending: (() -> Void)?
    @ObservationIgnored var loadFailure: Flows.Failure?

    init(entries: [Journal.Entry]) {
        today = .loaded(entries)
    }

    func set(_ delivery: Journal.Entry.Delivery, for id: String) {
        guard case var .loaded(entries) = today, let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].delivery = delivery
        today = .loaded(entries)
    }

    func deliverHeldRows() {
        today = .loaded((today.value ?? []) + held)
        held = []
    }

    /// Today as the store has it now: `.loading` before the first load, then its rows.
    func show(_ state: Flows.Loadable<[Journal.Entry]>) {
        today = state
    }

    func load() async {
        loads += 1
        if let loadFailure {
            today = .failed(loadFailure)
        }
    }

    func send(text: String) async -> Journal.WriteOutcome {
        whileSending?()
        if let sendOutcome {
            return sendOutcome
        }
        sent.append(text)
        lastID = "00000000-0000-4000-8000-\(String(format: "%012d", sent.count + 7000))"
        let row = Journal.Entry(
            local: lastID, kind: .typed, text: text, createdAt: Date(timeIntervalSince1970: 1_792_570_000),
            day: SampleJournalContent.today, delivery: .waiting
        )
        if holdsRows {
            held.append(row)
        } else {
            today = .loaded((today.value ?? []) + [row])
        }
        return .queued
    }

    func sendVoice(_: Journal.VoiceNote) async {}

    func retry(clientEntryId: String) async {
        set(.waiting, for: clientEntryId)
    }

    func acknowledgement(for _: String) -> String? {
        "got it."
    }

    func answer(_: Journal.Guess, verdict _: Journal.GuessVerdict) async -> Journal.GuessOutcome {
        outcome
    }

    func entries(cursor _: String?, query _: String?) async -> Result<Flows.Page<Journal.Entry>, Flows.Failure> {
        .failure(.notFound)
    }

    func entry(id _: String) async -> Result<Journal.Entry, Flows.Failure> {
        .failure(.notFound)
    }

    func edit(id _: String, text _: String) async -> Journal.WriteOutcome {
        .done
    }

    func delete(id _: String) async -> Journal.WriteOutcome {
        .done
    }

    func tookUpdates(id _: String) -> AsyncStream<Result<Journal.Took, Flows.Failure>> {
        AsyncStream { $0.finish() }
    }

    func correct(text _: String, about _: Journal.ClaimRef?) async -> Journal.CorrectionOutcome {
        .notACorrection
    }

    func confirm(_: Journal.ClaimRef, mode _: Journal.CorrectionMode, note _: String?) async -> Journal.CorrectionOutcome {
        .notACorrection
    }
}

@MainActor
struct JournalBriefShapeTests {
    @Test("opening a saved brief restores once before either play control is used")
    func openResumes() async {
        let store = ShapeEventStore(saved: .fresh(briefID: JournalBriefPlayTests.brief.id, at: Date())
            .applying(.started, at: Date())
            .applying(.progressed(seconds: 40, duration: 126), at: Date()))
        let (model, player, _) = setup(store)
        await model.open()
        #expect(player.seeks == [40])
        #expect(player.plays == 0)
        player.position = 50
        model.closeBrief()
        await model.open()
        #expect(player.seeks == [40])
        await model.play()
        #expect(player.plays == 1)
        #expect(player.loads.count == 1)
    }

    @Test("opening an unstarted brief keeps the card until playback starts")
    func openingKeepsCard() async {
        let (model, player, _) = setup()
        await model.open()
        #expect(player.state == .paused)
        #expect(model.shape == .big)
        model.closeBrief()
        #expect(model.shape == .big)
        player.state = .playing
        model.notePlayback()
        player.state = .paused
        model.notePlayback()
        #expect(model.shape == .mini)
        await model.flushShapeNotes()
    }

    private func setup(_ store: ShapeEventStore? = ShapeEventStore()) -> (JournalViewModel, ScriptedPlayback, ScriptedJournalData) {
        let data = ScriptedJournalData(entries: [])
        data.brief = .loaded(.ready(JournalBriefPlayTests.brief))
        let player = ScriptedPlayback()
        let model = JournalViewModel(data: data, today: SampleJournalContent.today, shapes: store)
        model.playback = player
        return (model, player, data)
    }

    @Test("three distinct activations compact; playing becomes mini and ended becomes played")
    func lifecycle() async {
        let store = ShapeEventStore()
        let (model, player, _) = setup(store)
        await model.readShapeRecord()
        #expect(model.shape == .big)
        await model.noteLook(token: 1)
        await model.noteLook(token: 1)
        await model.noteLook(token: 2)
        await model.noteLook(token: 3)
        #expect(model.record?.looks == 3)
        #expect(model.shape == .compact)
        #expect(model.briefCollapsed)
        await model.play()
        player.state = .playing
        model.notePlayback()
        #expect(model.shape == .mini)
        player.state = .ended
        model.notePlayback()
        #expect(model.shape == .done)
        #expect(model.briefCard?.state == .played)
        #expect(model.briefCollapsed)
        await model.flushShapeNotes()
        #expect(await store.eventNames() == ["look", "look", "look", "started", "ended"])
    }

    @Test("a mini resumes once at the saved position; a done brief loads at zero")
    func resume() async {
        for done in [false, true] {
            let store = ShapeEventStore(saved: .fresh(briefID: JournalBriefPlayTests.brief.id, at: Date())
                .applying(.started, at: Date())
                .applying(.progressed(seconds: 40, duration: 126), at: Date()))
            if done {
                await store.note(.ended, briefID: JournalBriefPlayTests.brief.id)
            }
            let (model, player, _) = setup(store)
            await model.play()
            #expect(player.loads.count == 1)
            #expect(player.seeks == (done ? [] : [40]))
            #expect(player.plays == 1)
        }
    }

    @Test("progress writes only on a ten second step and on pause")
    func progress() async {
        let store = ShapeEventStore()
        let (model, player, _) = setup(store)
        await model.play()
        player.state = .playing
        model.notePlayback()
        for seconds in [3.0, 7, 12] {
            player.position = seconds
            model.notePosition()
        }
        player.state = .paused
        model.notePlayback()
        await model.flushShapeNotes()
        #expect(await store.eventNames() == ["started", "progressed", "progressed"])
    }

    @Test("without a store the sample always stays big")
    func noStore() async {
        let (model, player, _) = setup(nil)
        for token in 0 ..< 5 {
            await model.noteLook(token: token)
        }
        await model.play()
        player.state = .playing
        model.notePlayback()
        #expect(model.shape == .big)
        #expect(model.record == nil)
    }

    @Test("another ready id reads its own fresh record")
    func anotherBrief() async {
        let store = ShapeEventStore()
        let (model, _, data) = setup(store)
        for token in 0 ..< 3 {
            await model.noteLook(token: token)
        }
        let base = JournalBriefPlayTests.brief
        data.brief = .loaded(.ready(.init(
            id: "another",
            date: base.date,
            kind: base.kind,
            parts: base.parts,
            audio: base.audio,
            createdAt: base.createdAt
        )))
        #expect(model.shape == .big)
        await model.readShapeRecord()
        #expect(model.record == nil)
        #expect(await store.readIDs() == [base.id, "another"])
    }
}

private actor ShapeEventStore: Flows.BriefShapeStore {
    private var saved: Flows.BriefShapeRecord?
    private var events: [String] = []
    private var reads: [String] = []

    init(saved: Flows.BriefShapeRecord? = nil) { self.saved = saved }

    func record(for briefID: String) -> Flows.BriefShapeRecord? {
        reads.append(briefID)
        return saved?.briefID == briefID ? saved : nil
    }

    func note(_ event: Flows.BriefShapeRecord.Event, briefID: String) {
        saved = (saved?.briefID == briefID ? saved : nil) ?? .fresh(briefID: briefID, at: Date())
        saved = saved?.applying(event, at: Date())
        switch event {
        case .look: events.append("look")
        case .started: events.append("started")
        case .progressed: events.append("progressed")
        case .ended: events.append("ended")
        }
    }

    func eventNames() -> [String] { events }
    func readIDs() -> [String] { reads }
}

/// The draft store, in memory (the app's is the person's own flags table).
private actor MemoryDraftStore: Flows.JournalDraftStore {
    private var text: String?

    func journalDraft() -> String? {
        text
    }

    func keepJournalDraft(_ text: String) {
        self.text = text
    }

    func clearJournalDraft() {
        text = nil
    }
}
