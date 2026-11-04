import AVFoundation
import Foundation
@testable import Retrospect
import Testing

@MainActor
@Suite(.timeLimit(.minutes(3)))
struct RealEnginePlaybackTests {
    func wav() throws -> URL {
        let rate = 8000, n = rate * 3 // long enough that a slow runner cannot skip the playing window between polls
        var d = Data()
        func u32(_ v: Int) { var x = UInt32(v).littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: Int) { var x = UInt16(v).littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append(Data("RIFF".utf8)); u32(36 + n * 2); d.append(Data("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        d.append(Data("data".utf8)); u32(n * 2)
        d.append(Data(count: n * 2))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("qa-\(UUID().uuidString).wav")
        try d.write(to: url)
        return url
    }

    func wait(_ p: Platform.Media.LivePlayback, _ want: Flows.PlaybackState, secs: Double = 30) async -> Bool {
        let end = Date().addingTimeInterval(secs)
        while Date() < end {
            if p.state == want {
                return true
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    @Test("the real engine plays to the end, replay from ended plays again, unload silences")
    func replay() async throws {
        let url = try wav()
        defer { try? FileManager.default.removeItem(at: url) }
        let center = NotificationCenter()
        let p = Platform.Media.LivePlayback(
            engine: Platform.Media.AVPlayerEngine(),
            session: Platform.Media.SystemAudioSession(center: center),
            resolve: { _, _ in url },
            log: Platform.Log.Recorder(),
            notifications: center
        )
        defer { p.unload() }
        let item = Flows.PlaybackItem(id: "x", kind: .brief, title: "t", parts: [], durationSeconds: 3)
        await p.load(item)
        // Play before the asynchronous AVPlayerItem becomes ready, as the live sheet does.
        p.play()
        let played = await wait(p, .playing)
        try #require(played, "plays: state \(p.state), position \(p.position)")
        let ended = await wait(p, .ended)
        try #require(ended, "reaches the end: state \(p.state), position \(p.position)")
        p.play()
        let again = await wait(p, .playing)
        try #require(again, "replay from the end plays again: state \(p.state), position \(p.position)")
        let ended2 = await wait(p, .ended)
        #expect(ended2, "and reaches the end again: state \(p.state), position \(p.position)")
        p.unload()
        #expect(p.state == .idle)
        #expect(p.item == nil)
    }
}
