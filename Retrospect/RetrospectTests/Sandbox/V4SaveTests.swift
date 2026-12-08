#if DEBUG
import Foundation
@testable import Retrospect
import Testing

/// S1 A (7 Dec, N4.4: "build A; tile-at-start waits on S4"): a session he said something in is saved into a new tile
/// when it stops (stop, a throw, or the quiet stop), and a touch keeps a quiet session going.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct V4SaveTests {
    @Test func aNewJournalsRecapIsHisFirstSixWords() {
        #expect(V4.recap(of: "I finally fixed the bike chain today") == "I finally fixed the bike chain…")
        #expect(V4.recap(of: "called mum after dinner") == "called mum after dinner")
        #expect(V4.recap(of: "") == "")
        #expect(V4.readyRecap == "one thing before the phone.")
    }

    @Test func onlyHisOwnWordsCountAsSomethingSaid() async throws {
        let run = V4Run(session: nil)
        #expect(!run.heSaidSomething)
        run.send("   ")
        #expect(!run.heSaidSomething)
        run.send("cooked for the first time in weeks")
        #expect(run.heSaidSomething)
    }

    /// TOGETHER 1 (7 Dec): a throw or the quiet stop closes before stop() runs, so the unsent words he typed are kept
    /// first and the session counts as said and is saved with them.
    @Test func unsentTypedWordsAreKeptOnAThrow() throws {
        let run = V4Run(session: nil)
        run.draft = "shoes by the door"
        #expect(!run.heSaidSomething)
        run.keepDraft()
        #expect(run.heSaidSomething)
        #expect(run.draft.isEmpty)
        #expect(V4.saved(from: run, index: 0).recap == "shoes by the door")
        let home = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Retrospect/Sandbox/VoiceDemo/V4Home.swift"), encoding: .utf8)
        // the draft goes in before the "something said" guard reads it (N22 put the ready-save rule between them)
        let kept = try #require(home.range(of: "run.keepDraft()"))
        let guarded = try #require(home.range(of: "guard saving == nil, run.heSaidSomething"))
        #expect(kept.upperBound < guarded.lowerBound)
    }

    @Test func aNewJournalIsSavedWithHisWordsAndTheirRecap() {
        let run = V4Run(session: nil)
        run.send("cooked for the first time in weeks")
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let saved = V4.saved(from: run, index: 2, at: date)
        #expect(saved.id == "saved-2")
        #expect(saved.title == "new journal")
        #expect(saved.day == "today")
        #expect(saved.recap == "cooked for the first time in…")
        #expect(saved.conversation.contains { !$0.0 && $0.1 == ["cooked for the first time in weeks"] })
    }

    @Test func theReadySessionIsSavedAsItselfWithRetrosLine() {
        let run = V4Run(session: V4.ready)
        run.send("the one thing was a walk round the block")
        let saved = V4.saved(from: run, index: 0)
        #expect(saved.id == "saved-0")
        #expect(saved.title == V4.ready.title)
        #expect(saved.recap == V4.readyRecap)
        #expect(saved.chapters.count == V4.ready.chapters.count)
        #expect(saved.conversation.count == V4.ready.conversation.count + 1)
    }

    @Test func theQuietClockShowsItsLastThreeSecondsAndATouchStartsItAgain() async throws {
        #expect(DemoVoiceSession.quietWarning == 3)
        let session = DemoVoiceSession()
        let brief = DemoVoiceSession.Brief(instructions: "", opener: "", readText: nil)
        // 150 s of quiet at 1/50 speed: 3 s, the warning 60 ms
        let mock = DemoVoiceMock(session: session, brief: brief, script: nil, timeScale: 0.02)
        var finished = false
        mock.onFinish = { finished = true }
        mock.start()
        var warned = false
        for _ in 0 ..< 4000 where !warned {
            try await Task.sleep(for: .milliseconds(1))
            warned = session.quietEndsAt != nil
        }
        #expect(warned)
        session.keepGoing()
        #expect(session.quietEndsAt == nil)
        #expect(session.kept == 1)
        try await Task.sleep(for: .milliseconds(40))
        #expect(session.quietEndsAt == nil)
        #expect(!mock.events.contains("quiet.stop"))
        for _ in 0 ..< 400 where !finished {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(finished)
        #expect(mock.events.last == "quiet.stop")
        #expect(session.endedQuiet)
    }

    @Test func wiredOnTheGridAndThePage() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Retrospect/Sandbox/VoiceDemo")
        let home = try String(contentsOf: root.appendingPathComponent("V4Home.swift"), encoding: .utf8)
        // the tile is the confirmation: no toast on the grid
        #expect(home.contains("V4ComposeBar(placeholder: \"new journal\", lit: \"plus\", jotting: $jotting) {"))
        #expect(home.contains("shelf.insert(session, at: 0)"))
        #expect(home.contains("run.heSaidSomething"))
        let page = try String(contentsOf: root.appendingPathComponent("V4SessionPage.swift"), encoding: .utf8)
        // blank paper takes the touch that keeps a quiet session going
        #expect(page.contains(".contentShape(Rectangle())"))
        #expect(page.contains("if run.quietEndsAt != nil || run.settled { run.keepGoing() }"))
        #expect(page.contains(".onChange(of: run.endedQuiet)"))
        let throwHost = try String(contentsOf: root.appendingPathComponent("V4Throw.swift"), encoding: .utf8)
        // landed: the card is drawn no more, so the cover's system dismissal carries no ghost across the grid
        #expect(throwHost.contains("Self.still { gone = true }"))
    }
}
#endif
