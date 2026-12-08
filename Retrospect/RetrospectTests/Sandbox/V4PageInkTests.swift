#if DEBUG
import Foundation
@testable import Retrospect
import Testing

/// S4 A (7 Dec, N7.2: "For the first one, we can do A. Like the new journal thing."): the blank journal's page, his
/// words wet then inked, the invitation, the gather and the blank tile. batch3-7dec/S4/NOTES §4 rules 1–21.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct V4PageInkTests {
    private static func source(_ name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Retrospect/Sandbox/VoiceDemo")
        return try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
    }

    // MARK: The ledger (rules 10 and 11)

    @Test func aWordKeepsTheSpaceOrPunctuationThatEndsIt() {
        #expect(V4InkLedger.tokens("I fixed  it. today") == ["I ", "fixed  ", "it. ", "today"])
        #expect(V4InkLedger.tokens("") == [])
        #expect(V4InkLedger.finished("chain "))
        #expect(V4InkLedger.finished("chain."))
        #expect(V4InkLedger.finished("well,"))
        #expect(!V4InkLedger.finished("chai"))
    }

    @Test func aWordInksWhenItIsFinishedAndNotBefore() {
        var ledger = V4InkLedger()
        ledger.take("I fix", at: 10)
        #expect(ledger.words.map(\.inkedAt) == [10, nil])
        ledger.take("I fixed ", at: 11)
        #expect(ledger.words.map(\.inkedAt) == [10, 11])
    }

    @Test func aPauseFinishesTheLastWord() {
        var ledger = V4InkLedger()
        ledger.take("so tired", at: 1)
        #expect(ledger.words.last?.inkedAt == nil)
        ledger.finishAll(at: 1 + V4Look.wordPause)
        #expect(ledger.words.last?.inkedAt == 1 + V4Look.wordPause)
        #expect(!ledger.moving(at: 1 + V4Look.wordPause + RInkBleed.window + 0.01))
    }

    @Test func aPasteInksWordByWordNotAsOneBlock() {
        var ledger = V4InkLedger()
        ledger.take("one two three ", at: 5)
        let times = ledger.words.compactMap(\.inkedAt)
        #expect(times.count == 3)
        #expect(abs(times[1] - times[0] - V4Look.inkStep) < 0.0001)
        #expect(abs(times[2] - times[1] - V4Look.inkStep) < 0.0001)
    }

    @Test func backspacingIntoAWordMakesItWetAgainAndKeepsTheRest() {
        var ledger = V4InkLedger()
        ledger.take("so tired ", at: 2)
        ledger.take("so ti", at: 3)
        #expect(ledger.words.map(\.inkedAt) == [2, nil])
    }

    @Test func wordsAlreadyThereWhenThePageOpensAreDry() {
        let ledger = V4InkLedger("kept words ", at: 100)
        #expect(!ledger.moving(at: 100))
    }

    // MARK: The look of a word (rule 10)

    @Test func wetIsLightAndInkedDriesToFull() {
        #expect(V4HisInk.look(elapsed: nil, reduceMotion: false).opacity == V4Look.wet)
        let start = V4HisInk.look(elapsed: 0, reduceMotion: false)
        #expect(start.opacity == V4Look.wet)
        #expect(start.stroke > 0)
        let dry = V4HisInk.look(elapsed: RInkBleed.duration, reduceMotion: false)
        #expect(dry.opacity == 1)
        #expect(dry.stroke < 0.001)
        #expect(dry.blur < 0.001)
    }

    @Test func reduceMotionInksWithNoBleed() {
        let look = V4HisInk.look(elapsed: 0, reduceMotion: true)
        #expect(look == RInkBleed.Look(opacity: 1, stroke: 0, blur: 0))
    }

    // MARK: The invitation (rules 2–6)

    @Test func theInvitationRisesStepsDownAndDriftsAway() {
        #expect(V4Invitation.offset(state: .rest, shown: true) == 0)
        #expect(V4Invitation.offset(state: .rest, shown: false) == V4Look.inviteRise)
        #expect(V4Invitation.offset(state: .focused, shown: true) == V4Look.wordsLine)
        #expect(V4Invitation.offset(state: .gone, shown: true) == V4Look.wordsLine + V4Look.inviteRise)
    }

    // MARK: The run and the blank tile (rules 1, 16, 21)

    @Test func theDraftAndItsBubbleAreOneRow() {
        let run = V4Run(session: nil)
        #expect(run.nextTypedID == "typed-0")
        run.send("a line")
        #expect(run.nextTypedID == "typed-1")
    }

    @Test func wordsLeftOnThePageAtStopAreKept() {
        let run = V4Run(session: nil)
        run.draft = "half a thought  "
        run.stop()
        #expect(run.draft.isEmpty)
        #expect(run.written.map(\.paragraphs) == [["half a thought"]])
        #expect(run.written.filter(\.isRetro).isEmpty)
        let empty = V4Run(session: nil)
        empty.draft = "   "
        empty.stop()
        #expect(empty.written.isEmpty)
    }

    @Test func aBlankJournalGetsItsOwnReplies() {
        #expect(V4Run.writtenReply(0, live: false, fresh: true) != V4Run.writtenReply(0, live: true))
        #expect(!V4Run.writtenReply(0, live: false, fresh: true).contains("Shorter"))
    }

    @Test func theBlankTileIsNamedAndKnown() {
        let tile = V4.blank(index: 3)
        #expect(tile.isBlank)
        #expect(tile.title == "new journal")
        #expect(!V4.earlier[0].isBlank)
    }

    @Test func thePageIsWiredToTheLedgerTheTileAndTheFold() throws {
        let page = try Self.source("V4SessionPage.swift")
        #expect(page.contains("ledger.take("))
        #expect(page.contains("ledger.finishAll("))
        #expect(page.contains("blankThread"))
        // the gather and Retro's first lines never nudge his words while they fit above the bar
        #expect(page.contains("private var follows: Bool"))
        let home = try Self.source("V4Home.swift")
        #expect(home.contains("func openFresh()"))
        #expect(home.contains("from: tile.id"))
        let bar = try Self.source("V4Bar.swift")
        #expect(bar.contains("onPage"))
        #expect(bar.contains("run.draft += \"\\n\""))
    }
}
#endif
