import Foundation
@testable import Retrospect
import Testing

struct BriefMiniContentTests {
    @Test("the journal mounts the shared mini; the live shell keeps its mini empty")
    func sourceWalk() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let page = try String(contentsOf: root.appendingPathComponent("Retrospect/Features/Journal/JournalPage/JournalPage.swift"), encoding: .utf8)
        #expect(page.contains("RMiniPlayer("))
        // the shell's own mini (PC.live.mini) is for episodes: the brief never fills it (the journal page has its own)
        let brief = Flows.PlaybackItem(id: "brief", kind: .brief, title: "brief", parts: [], durationSeconds: 126)
        #expect(!LiveShellRoot.showsMiniPlayer(item: brief, state: .playing))
    }

    @Test("live playback supplies remaining time, phase and progress; otherwise use the record")
    func content() {
        let record = Flows.BriefShapeRecord.fresh(briefID: "brief", at: Date())
            .applying(.progressed(seconds: 20, duration: 126), at: Date())
        let playing = BriefMiniContent.make(record: record, player: .playing, position: 40, duration: 126)
        #expect(playing.title == "today's brief")
        #expect(playing.subline == "1 min left")
        #expect(abs(playing.progress - 40.0 / 126) < 0.001)
        #expect(BriefMiniContent.make(record: record, player: .paused, position: 40, duration: 126)
            .subline == "paused · 1 min left")
        #expect(BriefMiniContent.make(record: record, player: .failed(.init(.unknown)), position: 40, duration: 126)
            .phase == .failed)
        let saved = BriefMiniContent.make(record: record, player: nil, position: 0, duration: nil)
        #expect(abs(saved.progress - 20.0 / 126) < 0.001)
    }
}
