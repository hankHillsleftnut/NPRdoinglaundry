#if DEBUG
import Foundation
@testable import Retrospect
import Testing

/// T1 A (7 Dec, "5. A"): typing inside a session. The pill becomes the field, Retro holds, the typed line lands in the
/// thread as his bubble and Retro writes back in bursts.
@MainActor
struct V4TypingTests {
    @Test func burstsGrowThreeWordsAtATime() {
        #expect(V4Run.bursts("one two three four five six seven") == ["one two three", "one two three four five six", "one two three four five six seven"])
        #expect(V4Run.bursts("one two") == ["one two"])
        #expect(V4Run.bursts("") == [])
        #expect(V4Run.answerDelay == 0.6 && V4Run.burstStep == 120 && V4Run.burstWords == 3)
    }

    @Test func writtenTurnsMergeByTimeWithTheEngine() {
        let base = Date(timeIntervalSince1970: 1000)
        let engine = [
            V4Run.Turn(id: "a", isRetro: true, paragraphs: ["hi"], began: base),
            V4Run.Turn(id: "c", isRetro: false, paragraphs: ["spoken"], began: base.addingTimeInterval(20)),
        ]
        let typed = [V4Run.Turn(id: "b", isRetro: false, paragraphs: ["typed"], began: base.addingTimeInterval(10), written: true)]
        #expect(V4Run.merged(engine, typed).map(\.id) == ["a", "b", "c"])
        #expect(V4Run.merged(engine, []).map(\.id) == ["a", "c"])
        // a tie keeps the engine's line first
        let tie = [V4Run.Turn(id: "t", isRetro: false, paragraphs: ["x"], began: base, written: true)]
        #expect(V4Run.merged(engine, tie).map(\.id) == ["a", "t", "c"])
    }

    @Test func sendOnASavedPageLandsHisBubbleThenRetroWrites() async throws {
        let run = V4Run(session: nil)
        run.send("   ")
        #expect(run.turns.isEmpty)
        run.send("it felt shorter today ")
        #expect(run.turns.map(\.paragraphs) == [["it felt shorter today"]])
        #expect(run.turns.first?.isRetro == false && run.turns.first?.written == true)
        try await Task.sleep(for: .seconds(2.5))
        let reply = try #require(run.turns.last)
        #expect(reply.isRetro && reply.written)
        // S4 A: a blank journal (no session) answers what he wrote, with its own lines
        #expect(reply.paragraphs.first == V4Run.writtenReply(0, live: false, fresh: true))
    }

    @Test func typingWithoutARunningSessionHoldsNothing() {
        let run = V4Run(session: nil)
        run.beginTyping()
        #expect(run.typing)
        #expect(!run.isPaused)
        run.endTyping()
        #expect(!run.typing)
    }

    @Test func barsHaveNoPencilAndThePillTypes() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Retrospect/Sandbox/VoiceDemo")
        let bar = try String(contentsOf: root.appendingPathComponent("V4Bar.swift"), encoding: .utf8)
        #expect(!bar.contains("\"pencil\""))
        #expect(bar.contains("run.beginTyping()"))
        #expect(bar.contains("if !now { run.endTyping() }"))
        let page = try String(contentsOf: root.appendingPathComponent("V4SessionPage.swift"), encoding: .utf8)
        #expect(page.contains(".scrollDismissesKeyboard(.interactively)"))
        #expect(page.contains(".interactiveDismissDisabled(run.typing || jotting)"))
    }
}
#endif
