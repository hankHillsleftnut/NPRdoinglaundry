import AVFoundation
import CryptoKit
import Foundation

extension Platform.Speech {
    /// Plays one clip of Retro's voice.
    @MainActor
    protocol ClipPlaying: AnyObject {
        /// Plays `clip` and returns when it ends: true when it played through, false when it was stopped or could not play.
        func play(_ clip: Data) async -> Bool
        func stop()
    }

    /// Keeps the fixed lines' audio between launches, so a question starts at once the second time.
    protocol ClipKeeping: Sendable {
        func read(_ line: String) -> Data?
        func write(_ clip: Data, for line: String)
    }

    /// F338: Retro's real voice, from the server's voice door (`POST /v2/voice/speak`, ElevenLabs). There is no
    /// phone synthesizer here or anywhere behind `Speaking`: when a line has no audio (the door is down, off, or
    /// slow) `speak` answers `.silent` and the page shows the words.
    ///
    /// - Fixed lines (`prepare`) are fetched in one request, kept in memory and on disk, so they start instantly.
    /// - Any other line (a reflection) is fetched when asked for, waiting at most `VoiceTiming.voiceFetchTimeout`.
    /// - After a failed fetch nothing is fetched for `VoiceTiming.voiceRetryAfter`: a door that is down costs one
    ///   wait, not one per line.
    /// Nothing said is logged, and a reflection's audio is never kept.
    @MainActor
    final class ServerVoice: Speaking {
        /// Asks the door for `lines`; `fixed` marks lines that are the same for everyone. One clip per line, in
        /// order; nil for a line with no audio. An empty array is a failed request.
        typealias Fetch = @Sendable (_ lines: [String], _ fixed: Bool) async -> [Data?]

        private let fetch: Fetch
        private let player: any ClipPlaying
        private let keeper: (any ClipKeeping)?
        private let clock: any Clock<Duration>
        private let now: () -> Date
        /// Fixed lines ready to play.
        private var clips: [String: Data] = [:]
        /// Fixed lines being fetched now.
        private var pending: Set<String> = []
        private var waiters: [UUID: (line: String, continuation: CheckedContinuation<Data?, Never>)] = [:]
        private var failedAt: Date?
        /// Counts speaks and stops, so a line stopped while its audio was on the way is never played late.
        private var generation = 0

        init(
            fetch: @escaping Fetch,
            player: any ClipPlaying,
            keeper: (any ClipKeeping)? = nil,
            clock: any Clock<Duration> = ContinuousClock(),
            now: @escaping () -> Date = Date.init
        ) {
            self.fetch = fetch
            self.player = player
            self.keeper = keeper
            self.clock = clock
            self.now = now
        }

        /// A line as it is asked for and kept: trimmed.
        nonisolated static func line(_ text: String) -> String {
            text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        private var isDown: Bool {
            guard let failedAt else { return false }
            return now().timeIntervalSince(failedAt) < VoiceTiming.voiceRetryAfter.seconds
        }

        func prepare(_ lines: [String]) {
            var missing: [String] = []
            for line in lines.map(Self.line) where !line.isEmpty && clips[line] == nil && !pending.contains(line) && !missing.contains(line) {
                if let kept = keeper?.read(line) {
                    clips[line] = kept
                } else {
                    missing.append(line)
                }
            }
            guard !missing.isEmpty, !isDown else { return }
            pending.formUnion(missing)
            Task { [fetch] in
                let fetched = await fetch(missing, true)
                self.prepared(missing, fetched)
            }
        }

        private func prepared(_ lines: [String], _ fetched: [Data?]) {
            let ok = fetched.count == lines.count && fetched.contains { $0 != nil }
            failedAt = ok ? nil : now()
            for (index, line) in lines.enumerated() {
                pending.remove(line)
                let clip = ok ? fetched[index] : nil
                if let clip {
                    clips[line] = clip
                    keeper?.write(clip, for: line)
                }
                for (id, waiter) in waiters where waiter.line == line {
                    waiters[id] = nil
                    waiter.continuation.resume(returning: clip)
                }
            }
        }

        func speak(_ text: String) async -> Spoken {
            let line = Self.line(text)
            guard !line.isEmpty else { return .silent }
            generation += 1
            let current = generation
            let clip = await audio(for: line)
            guard current == generation else { return .stopped }
            guard let clip else { return .silent }
            let played = await player.play(clip)
            if played {
                return .heard
            }
            // stopped by us (the count moved), or the clip could not play: then the words are shown
            return current == generation ? .silent : .stopped
        }

        func stop() {
            generation += 1
            player.stop()
            // a line waiting for its audio is let go at once
            let waiting = waiters
            waiters = [:]
            waiting.values.forEach { $0.continuation.resume(returning: nil) }
        }

        private func audio(for line: String) async -> Data? {
            if let ready = clips[line] {
                return ready
            }
            if let kept = keeper?.read(line) {
                clips[line] = kept
                return kept
            }
            if pending.contains(line) {
                return await waitForPrepared(line)
            }
            guard !isDown else { return nil }
            let fetched = await fetch([line], false)
            let clip = fetched.first.flatMap(\.self)
            failedAt = clip == nil ? now() : nil
            return clip
        }

        /// A fixed line still on its way (the very first launch): wait for it, but never longer than a fetch may take.
        private func waitForPrepared(_ line: String) async -> Data? {
            let id = UUID()
            let clock = clock
            let timeout = Task { [weak self] in
                try? await clock.sleep(for: VoiceTiming.voiceFetchTimeout)
                guard !Task.isCancelled else { return }
                self?.release(id)
            }
            let clip = await withCheckedContinuation { waiters[id] = (line, $0) }
            timeout.cancel()
            return clip
        }

        private func release(_ id: UUID) {
            waiters.removeValue(forKey: id)?.continuation.resume(returning: nil)
        }
    }

    /// Plays a clip through the conversation's audio session.
    @MainActor
    final class AVClipPlayer: NSObject, ClipPlaying, AVAudioPlayerDelegate {
        private var player: AVAudioPlayer?
        private var waiting: CheckedContinuation<Bool, Never>?

        func play(_ clip: Data) async -> Bool {
            stop()
            guard let player = try? AVAudioPlayer(data: clip, fileTypeHint: AVFileType.mp3.rawValue) else { return false }
            try? ConversationAudio.activate()
            player.delegate = self
            guard player.prepareToPlay(), player.play() else { return false }
            self.player = player
            return await withCheckedContinuation { waiting = $0 }
        }

        func stop() {
            player?.stop()
            player = nil
            finish(false)
        }

        private func finish(_ played: Bool) {
            let continuation = waiting
            waiting = nil
            continuation?.resume(returning: played)
        }

        private func ended(_ key: ObjectIdentifier, played: Bool) {
            guard let player, ObjectIdentifier(player) == key else { return }
            self.player = nil
            finish(played)
        }

        nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
            let key = ObjectIdentifier(player)
            Task { @MainActor in self.ended(key, played: flag) }
        }

        nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error _: (any Error)?) {
            let key = ObjectIdentifier(player)
            Task { @MainActor in self.ended(key, played: false) }
        }
    }

    /// The fixed lines' audio in the caches folder (the system may clear it; then it is fetched again). Files are
    /// named by a hash of the line, so no words are in a file name. Clips live in a folder named for the week they
    /// were fetched in, and older weeks' folders are removed: the voice on the server may have changed since. (A
    /// folder per week, not file dates: file timestamps are a declared-reason API the app does not use.)
    struct DiskClips: ClipKeeping {
        static let keptFor: TimeInterval = 7 * 24 * 3600
        let root: URL
        let folder: URL

        init(root: URL? = nil, now: Date = Date()) {
            let base = root ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("retro-voice-v1", isDirectory: true)
            self.root = base
            folder = base.appendingPathComponent(String(Int(now.timeIntervalSince1970 / Self.keptFor)), isDirectory: true)
        }

        private func file(for line: String) -> URL {
            let name = SHA256.hash(data: Data(line.utf8)).map { String(format: "%02x", $0) }.joined()
            return folder.appendingPathComponent(name).appendingPathExtension("mp3")
        }

        func read(_ line: String) -> Data? {
            guard let clip = try? Data(contentsOf: file(for: line)), !clip.isEmpty else { return nil }
            return clip
        }

        func write(_ clip: Data, for line: String) {
            let files = FileManager.default
            if !files.fileExists(atPath: folder.path) {
                // a new week: the weeks before go
                let weeks = (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
                for old in weeks where old.lastPathComponent != folder.lastPathComponent {
                    try? files.removeItem(at: old)
                }
                try? files.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            try? clip.write(to: file(for: line), options: .atomic)
        }
    }
}

private extension Duration {
    var seconds: TimeInterval {
        TimeInterval(components.seconds) + TimeInterval(components.attoseconds) / 1e18
    }
}
