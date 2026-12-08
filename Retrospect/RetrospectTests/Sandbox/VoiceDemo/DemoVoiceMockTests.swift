#if DEBUG
import Foundation
@testable import Retrospect
import Testing

/// The silent GPT-Live stand-in plays the ready session in the designed order: connect, read the page, then each
/// turn of V4.readyScript (his words, Retro's reply) in turn, and stops itself after the quiet limit.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct DemoVoiceMockTests {
    @Test("the mock's events follow the ready script, in order")
    func eventOrderMatchesScript() async throws {
        let session = DemoVoiceSession()
        let brief = DemoVoiceSession.Brief(instructions: "", opener: "", readText: "A short page to read.")
        let mock = DemoVoiceMock(session: session, brief: brief, script: V4.readyScript, timeScale: 0.002)
        var finished = false
        mock.onFinish = { finished = true }
        mock.start()
        for _ in 0 ..< 1600 where !finished {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(finished)
        let turns = V4.readyScript.enumerated().map { "\($0.element.isRetro ? "retro" : "him").\($0.offset)" }
        #expect(mock.events == ["connecting", "started", "read.begin", "read.end"] + turns + ["script.end", "quiet.stop"])
        #expect(session.lines.map(\.isRetro) == V4.readyScript.map(\.isRetro))
        #expect(session.lines.map(\.text) == V4.readyScript.map { $0.paragraphs.joined(separator: " ") })
        #expect(session.phase == .ended)
        #expect(session.engine?.label == "gpt-live-1.1 · mock")
    }
}
#endif
