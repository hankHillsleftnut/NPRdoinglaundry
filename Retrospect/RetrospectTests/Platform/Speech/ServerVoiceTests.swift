import Foundation
@testable import Retrospect
import Testing

/// F338 (founder, 16 Nov): "We should never use iPhone TTS for this. It should be like a real voice." Retro's voice
/// is the server's; these prove the fixed lines are fetched once and start from memory or disk, a reflection is
/// fetched when asked for and never kept, and every failure is `.silent` (the page shows the words): nothing here
/// can speak with the phone's own synthesizer, because there is none behind `Speaking`.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ServerVoiceTests {
    typealias Voice = Platform.Speech.ServerVoice
    private let question = "first, where are you based?"
    private let nudge = "take your time."

    private func clip(_ line: String) -> Data {
        Data("mp3:\(line)".utf8)
    }

    @Test("the fixed lines are fetched in one request, marked fixed, and then said from memory with no request at all")
    func preparedLinesStartAtOnce() async {
        let door = Door()
        let player = SpyPlayer()
        let voice = Voice(fetch: door.fetch, player: player)
        voice.prepare([question, nudge, question, "  "])
        await until { await door.calls.count == 1 }
        await until { await door.answered == 1 }
        #expect(await door.calls == [.init(lines: [question, nudge], fixed: true)])
        await settle()
        #expect(await voice.speak(question) == .heard)
        #expect(await voice.speak(nudge) == .heard)
        #expect(player.played == [clip(question), clip(nudge)])
        #expect(await door.calls.count == 1, "nothing fetched again")
        voice.prepare([question, nudge])
        await settle()
        #expect(await door.calls.count == 1, "already ready: not asked for twice")
    }

    @Test("a reflection is fetched when it is said, not marked fixed, and never kept")
    func reflectionIsFetchedEachTime() async {
        let door = Door()
        let player = SpyPlayer()
        let keeper = MemoryKeeper()
        let voice = Voice(fetch: door.fetch, player: player, keeper: keeper)
        #expect(await voice.speak("the bay area. noted.") == .heard)
        #expect(await voice.speak("the bay area. noted.") == .heard)
        #expect(await door.calls == [.init(lines: ["the bay area. noted."], fixed: false), .init(lines: ["the bay area. noted."], fixed: false)])
        #expect(keeper.written.isEmpty, "a person's reflection never reaches the disk")
    }

    @Test("the door failing: the line is silent, nothing is played, and the door is left alone for a while before it is asked again")
    func failureIsSilent() async {
        let door = Door()
        await door.fail(true)
        let player = SpyPlayer()
        let time = Time()
        let voice = Voice(fetch: door.fetch, player: player, now: { time.now })
        #expect(await voice.speak(question) == .silent)
        #expect(await voice.speak(nudge) == .silent)
        #expect(player.played.isEmpty)
        #expect(await door.calls.count == 1, "a door that is down costs one wait, not one per line")
        voice.prepare([question])
        await settle()
        #expect(await door.calls.count == 1)
        await door.fail(false)
        time.now += 31
        #expect(await voice.speak(question) == .heard)
        #expect(await door.calls.count == 2)
    }

    @Test("one line of a batch without audio: that line is silent, the others are said")
    func partialBatch() async {
        let door = Door()
        await door.skip([nudge])
        let player = SpyPlayer()
        let voice = Voice(fetch: door.fetch, player: player)
        voice.prepare([question, nudge])
        await until { await door.answered == 1 }
        await settle()
        #expect(await voice.speak(question) == .heard)
        // not ready: asked for once more on its own, and still nothing
        #expect(await voice.speak(nudge) == .silent)
        #expect(player.played == [clip(question)])
    }

    @Test("a clip that cannot play is silent (the words are shown), never anything else")
    func unplayableIsSilent() async {
        let door = Door()
        let player = SpyPlayer()
        player.plays = false
        let voice = Voice(fetch: door.fetch, player: player)
        #expect(await voice.speak(question) == .silent)
    }

    @Test("stopped while playing: the line ends as stopped, at once")
    func stopWhilePlaying() async {
        let door = Door()
        let player = SpyPlayer()
        player.holds = true
        let voice = Voice(fetch: door.fetch, player: player)
        let saying = Task { await voice.speak(question) }
        await until { player.isPlaying }
        voice.stop()
        #expect(await saying.value == .stopped)
        #expect(player.stops == 1)
    }

    @Test("stopped while its audio is on the way: the clip is never played late")
    func stopWhileFetching() async {
        let door = Door()
        await door.hold(true)
        let player = SpyPlayer()
        let voice = Voice(fetch: door.fetch, player: player)
        let saying = Task { await voice.speak(question) }
        await until { await door.calls.count == 1 }
        voice.stop()
        await door.release()
        #expect(await saying.value == .stopped)
        #expect(player.played.isEmpty)
    }

    @Test("a fixed line asked for while its batch is still on the way waits for it, and is said when it lands")
    func waitsForTheBatch() async {
        let door = Door()
        await door.hold(true)
        let player = SpyPlayer()
        let voice = Voice(fetch: door.fetch, player: player, clock: TestClock())
        voice.prepare([question])
        await until { await door.calls.count == 1 }
        let saying = Task { await voice.speak(question) }
        await settle()
        #expect(player.played.isEmpty)
        await door.release()
        #expect(await saying.value == .heard)
        #expect(await door.calls.count == 1, "not fetched a second time")
    }

    @Test("M2: a cold server: the first line shows its words after 2.5 s, later lines at once, and the voice is back when the audio lands")
    func slowBatchIsSilent() async {
        let door = Door()
        await door.hold(true)
        let player = SpyPlayer()
        let clock = TestClock()
        let voice = Voice(fetch: door.fetch, player: player, clock: clock)
        voice.prepare([question, nudge])
        await until { await door.calls.count == 1 }
        let saying = Task { await voice.speak(question) }
        await until { clock.pendingSleeps == 1 }
        clock.advance(by: VoiceTiming.voiceWait - .milliseconds(1))
        await settle()
        #expect(clock.pendingSleeps == 1, "still waiting just before 2.5 s")
        clock.advance(by: .milliseconds(1))
        #expect(await saying.value == .silent)
        // the server is still cold: nothing else waits on it, neither a prepared line nor a reflection
        #expect(await voice.speak(nudge) == .silent)
        #expect(await voice.speak("the bay area. noted.") == .silent)
        #expect(clock.pendingSleeps == 0, "no second wait")
        #expect(await door.calls.count == 1, "and no new request")
        #expect(player.played.isEmpty)
        // the audio lands late: it was kept loading, so the next lines are said
        await door.release()
        await until { await door.answered == 1 }
        await settle()
        #expect(await voice.speak(question) == .heard)
        #expect(await voice.speak(nudge) == .heard)
        #expect(player.played == [clip(question), clip(nudge)])
    }

    @Test("M2: a reflection slower than 2.5 s is shown, not waited for; when it lands late it is not played")
    func slowReflectionIsSilent() async {
        let door = Door()
        await door.hold(true)
        let player = SpyPlayer()
        let clock = TestClock()
        let voice = Voice(fetch: door.fetch, player: player, clock: clock)
        let saying = Task { await voice.speak("the bay area. noted.") }
        await until { clock.pendingSleeps == 1 }
        clock.advance(by: VoiceTiming.voiceWait)
        #expect(await saying.value == .silent)
        await door.release()
        await until { await door.answered == 1 }
        await settle()
        #expect(player.played.isEmpty, "a late reflection is never said over the next question")
        // the door answered, so the next line waits for its audio again
        #expect(await voice.speak("london. noted.") == .heard)
    }

    @Test("F371: audio that came with the reflection's text is said with no request, once, and is never kept")
    func heldAudioNeedsNoRequest() async {
        let door = Door()
        let player = SpyPlayer()
        let keeper = MemoryKeeper()
        let voice = Voice(fetch: door.fetch, player: player, keeper: keeper)
        voice.hold(Data("mp3:held".utf8), for: "the bay area. noted.")
        voice.warm("the bay area. noted.")
        #expect(await voice.speak("the bay area. noted.") == .heard)
        #expect(player.played == [Data("mp3:held".utf8)])
        #expect(await door.calls.isEmpty, "one round trip gave the words and the voice")
        #expect(keeper.written.isEmpty)
        // said once: a second time it is fetched like any other line
        #expect(await voice.speak("the bay area. noted.") == .heard)
        #expect(await door.calls.count == 1)
    }

    @Test("F365: a warmed reflection is fetched as soon as its text exists, and said from that fetch")
    func warmedLine() async {
        let door = Door()
        let player = SpyPlayer()
        let voice = Voice(fetch: door.fetch, player: player)
        voice.warm("london. noted.")
        await until { await door.answered == 1 }
        await settle()
        #expect(await door.calls == [.init(lines: ["london. noted."], fixed: false)])
        #expect(await voice.speak("london. noted.") == .heard)
        #expect(await door.calls.count == 1, "not fetched twice")
    }

    @Test("the wait for audio sits under every other timeout, so the words always come first")
    func timingsAreOrdered() {
        #expect(VoiceTiming.voiceWait < VoiceTiming.voiceFetchTimeout)
        #expect(VoiceTiming.voiceFetchTimeout < VoiceTiming.voicePrepareTimeout)
        #expect(VoiceTiming.reflectTimeout + VoiceTiming.voiceWait < .seconds(7), "a reflection never holds the turn 7 s")
    }

    @Test("fixed lines are kept on disk: a later launch says them with no request; a week on they are fetched again and the old ones go")
    func keptOnDisk() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let today = Date(timeIntervalSince1970: 1_800_000_000)
        let disk = Platform.Speech.DiskClips(root: root, now: today)
        let door = Door()
        let first = Voice(fetch: door.fetch, player: SpyPlayer(), keeper: disk)
        first.prepare([question])
        await until { await door.answered == 1 }
        await until { disk.read(question) != nil }
        #expect(disk.read(question) == clip(question))
        let names = try FileManager.default.contentsOfDirectory(atPath: disk.folder.path)
        #expect(names.count == 1 && names.allSatisfy { !$0.contains("where") && $0.hasSuffix(".mp3") }, "no words in a file name")

        let player = SpyPlayer()
        let later = Voice(fetch: door.fetch, player: player, keeper: Platform.Speech.DiskClips(root: root, now: today))
        later.prepare([question])
        #expect(await later.speak(question) == .heard)
        #expect(await door.calls.count == 1, "the second launch asks the door for nothing")
        #expect(player.played == [clip(question)])

        let nextWeek = Platform.Speech.DiskClips(root: root, now: today.addingTimeInterval(Platform.Speech.DiskClips.keptFor))
        #expect(nextWeek.read(question) == nil, "the server's voice may have changed since")
        nextWeek.write(clip(nudge), for: nudge)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == [nextWeek.folder.lastPathComponent], "last week's clips are gone")
    }

    @Test("the live fetch: 16 lines a request, a line over the door's limit is never sent, a failed request is no answer")
    func liveFetch() async {
        let lines = (0 ..< 20).map { "line \($0)" } + [String(repeating: "a", count: 301)]
        let sent = Requests()
        let clips = await Voice.fetch(lines, fixed: true) { door in
            await sent.add(door.content.lines)
            return door.content.lines.map { Data($0.utf8) }
        }
        #expect(await sent.all.map(\.count) == [16, 4])
        #expect(clips.count == 21)
        #expect(clips[0] == Data("line 0".utf8) && clips[19] == Data("line 19".utf8))
        #expect(clips[20] == nil, "too long for the door: shown silently")
        #expect(await Voice.fetch(["a", "b"], fixed: false) { _ in nil }.isEmpty)
        #expect(await Voice.fetch(["a", "b"], fixed: false) { _ in [Data()] }.isEmpty, "an answer of the wrong length is not trusted")
    }

    // MARK: Helpers

    private func until(_ condition: () async -> Bool) async {
        for _ in 0 ..< 20000 where await !condition() {
            await Task.yield()
        }
    }

    private func settle() async {
        for _ in 0 ..< 200 {
            await Task.yield()
        }
    }
}

// MARK: - Test doubles

/// The voice door: each line's audio is "mp3:" + the line.
private actor Door {
    struct Call: Equatable {
        let lines: [String]
        let fixed: Bool
    }

    private(set) var calls: [Call] = []
    private(set) var answered = 0
    private var fails = false
    private var holds = false
    private var skipped: Set<String> = []
    private var held: [CheckedContinuation<Void, Never>] = []

    func fail(_ value: Bool) {
        fails = value
    }

    func hold(_ value: Bool) {
        holds = value
    }

    func skip(_ lines: Set<String>) {
        skipped = lines
    }

    func release() {
        holds = false
        held.forEach { $0.resume() }
        held = []
    }

    nonisolated var fetch: Platform.Speech.ServerVoice.Fetch {
        { lines, fixed in await self.answer(lines, fixed) }
    }

    private func answer(_ lines: [String], _ fixed: Bool) async -> [Data?] {
        calls.append(Call(lines: lines, fixed: fixed))
        if holds {
            await withCheckedContinuation { held.append($0) }
        }
        answered += 1
        if fails {
            return []
        }
        return lines.map { skipped.contains($0) ? nil : Data("mp3:\($0)".utf8) }
    }
}

private actor Requests {
    private(set) var all: [[String]] = []

    func add(_ lines: [String]) {
        all.append(lines)
    }
}

@MainActor
private final class SpyPlayer: Platform.Speech.ClipPlaying {
    private(set) var played: [Data] = []
    private(set) var stops = 0
    var plays = true
    var holds = false
    private var waiting: CheckedContinuation<Bool, Never>?

    var isPlaying: Bool {
        waiting != nil
    }

    func play(_ clip: Data) async -> Bool {
        guard plays else { return false }
        played.append(clip)
        if holds {
            return await withCheckedContinuation { waiting = $0 }
        }
        return true
    }

    func stop() {
        stops += 1
        waiting?.resume(returning: false)
        waiting = nil
    }
}

private final class MemoryKeeper: Platform.Speech.ClipKeeping, @unchecked Sendable {
    private let lock = NSLock()
    private var clips: [String: Data] = [:]

    var written: [String: Data] {
        lock.withLock { clips }
    }

    func read(_ line: String) -> Data? {
        lock.withLock { clips[line] }
    }

    func write(_ clip: Data, for line: String) {
        lock.withLock { clips[line] = clip }
    }
}

private final class Time: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
}
