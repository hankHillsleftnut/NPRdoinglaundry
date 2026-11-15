import Foundation

extension Platform {
    /// Audio the player plays (PL3.1b): where it comes from and whether it can be played now.
    enum Media {}
}

extension Platform.Media {
    /// Gives the player a file to play for a brief (contract PL3.1 §2). The audio is downloaded once, on first
    /// play, into the caches folder under the brief's id; later plays (and offline plays) use the file. A signed
    /// link that would run out before the brief has finished playing is never used: the brief is fetched again
    /// first. Everything it keeps is erased on sign-out.
    actor Source {
        enum Failure: Error, Equatable {
            /// Offline, and this audio isn't on the phone.
            case offline
            /// There is no audio to play, and why (P.load-audio: the reason goes to the log, never to the person).
            case unavailable(Platform.Media.Trouble)
        }

        /// A signed link must stay good for the whole brief at the playback speed, and this long on top.
        static let linkMargin: TimeInterval = 5 * 60

        private let directory: URL
        private let now: @Sendable () -> Date
        private let isOnline: @Sendable () async -> Bool
        /// Downloads `url` to a temporary file and returns it.
        private let download: @Sendable (URL) async throws -> URL
        /// Fetches the latest brief again (a new signed link).
        private let refetch: @Sendable () async throws -> Flows.Journal.Brief?

        init(
            directory: URL = URL.cachesDirectory.appendingPathComponent("Platform/audio", isDirectory: true),
            now: @escaping @Sendable () -> Date = { Date() },
            isOnline: @escaping @Sendable () async -> Bool,
            download: @escaping @Sendable (URL) async throws -> URL = Source.downloadChecked,
            refetch: @escaping @Sendable () async throws -> Flows.Journal.Brief?
        ) {
            self.directory = directory
            self.now = now
            self.isOnline = isOnline
            self.download = download
            self.refetch = refetch
        }

        /// The file to play for `brief` at `rate`. Throws `.offline` when the audio isn't on the phone and
        /// there's no connection, `.unavailable` (with the reason) when there is no audio to get.
        func playableFile(for brief: Flows.Journal.Brief, rate: Double) async throws -> URL {
            guard let audio = brief.audio else { throw Failure.unavailable(.noAudioLink) }
            let refetch = refetch
            return try await keepAndPlay(
                id: brief.id, link: Link(url: audio.url, expiresAt: audio.expiresAt, durationSeconds: audio.durationSeconds), rate: rate
            ) {
                guard let fresh = try await refetch(), fresh.id == brief.id, let freshAudio = fresh.audio else { return nil }
                return Link(url: freshAudio.url, expiresAt: freshAudio.expiresAt, durationSeconds: freshAudio.durationSeconds)
            }
        }

        /// The file to play for an episode by its id (FR.b5.tease), under the same rules as a brief's: kept under the id,
        /// a link that would run out before the episode ends at `rate` is fetched again first (`refetch` answers the
        /// episode's new signed audio), an empty download is never kept.
        func playableFile(
            id: String, audio: Backend.Podcasts.Audio, durationSeconds: Double, rate: Double,
            refetch: @Sendable () async throws -> Backend.Podcasts.Audio?
        ) async throws -> URL {
            let length = audio.durationSeconds ?? durationSeconds
            return try await keepAndPlay(
                id: id, link: Link(url: audio.url, expiresAt: audio.expiresAt, durationSeconds: length), rate: rate
            ) {
                guard let fresh = try await refetch() else { return nil }
                return Link(url: fresh.url, expiresAt: fresh.expiresAt, durationSeconds: fresh.durationSeconds ?? length)
            }
        }

        /// The episode's file already on the phone, for when its signed link cannot be had (offline, or a saved
        /// answer whose link ran out). Only a whole kept download counts: the length it was fetched for is on disk
        /// and the file is not empty. No link is needed to play what is already here.
        func keptFile(id: String) -> URL? {
            let file = fileURL(id)
            guard !erased, keptDuration(id) != nil, FileManager.default.fileExists(atPath: file.path), Self.isUsable(file) else {
                return nil
            }
            return file
        }

        /// A signed audio link and the length of what it plays.
        private struct Link {
            let url: URL
            let expiresAt: Date
            let durationSeconds: Double
        }

        /// The one body: the kept file if it is the right length, else (online) download, with the link fetched again
        /// first when it would run out before the audio has played.
        private func keepAndPlay(id: String, link: Link, rate: Double, fresh: () async throws -> Link?) async throws -> URL {
            let file = fileURL(id)
            if keptDuration(id) == link.durationSeconds, FileManager.default.fileExists(atPath: file.path) {
                return file
            }
            guard await isOnline() else { throw Failure.offline }
            var current = link
            let needed = link.durationSeconds / max(rate, 0.1) + Self.linkMargin
            if link.expiresAt.timeIntervalSince(now()) < needed {
                guard let renewed = try await fresh() else { throw Failure.unavailable(.linkNotRenewed) }
                current = renewed
            }
            let temporary: URL
            do {
                temporary = try await download(current.url)
            } catch let failure as Failure {
                throw failure
            } catch {
                throw Failure.unavailable(.downloadFailed)
            }
            // an empty download is never kept as the audio
            guard Self.isUsable(temporary), !erased else {
                try? FileManager.default.removeItem(at: temporary)
                throw Failure.unavailable(.downloadEmpty)
            }
            try store(temporary, as: id, duration: current.durationSeconds)
            return file
        }

        /// The default download: a non-2xx answer (an expired link's 403, a CDN error page) throws, so its body is never kept.
        @Sendable
        static func downloadChecked(_ url: URL) async throws -> URL {
            let (file, response) = try await URLSession.shared.download(from: url)
            guard Self.accepts(response) else {
                try? FileManager.default.removeItem(at: file)
                throw Failure.unavailable(Self.refusal(response))
            }
            return file
        }

        /// A 2xx HTTP answer (anything that is not HTTP is refused).
        static func accepts(_ response: URLResponse) -> Bool {
            guard let http = response as? HTTPURLResponse else { return false }
            return (200 ..< 300).contains(http.statusCode)
        }

        /// Why an answer that is not 2xx is no audio: a 4xx is the address refusing (the signed link ran out, or the
        /// file is not in storage); anything else is the download failing.
        static func refusal(_ response: URLResponse) -> Platform.Media.Trouble {
            guard let http = response as? HTTPURLResponse, (400 ..< 500).contains(http.statusCode) else { return .downloadFailed }
            return .downloadRefused
        }

        static func isUsable(_ file: URL) -> Bool {
            let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
            return size > 0
        }

        private(set) var erased = false

        /// Sign-out: every file goes, and nothing is stored after it (a download still running lands nowhere).
        func erase() {
            erased = true
            try? FileManager.default.removeItem(at: directory)
        }

        private func fileURL(_ briefID: String) -> URL {
            directory.appendingPathComponent("\(briefID).mp3")
        }

        private func lengthURL(_ briefID: String) -> URL {
            directory.appendingPathComponent("\(briefID).length")
        }

        /// The length the kept file was fetched for; a brief whose length changed gets its audio replaced.
        private func keptDuration(_ briefID: String) -> Double? {
            (try? String(contentsOf: lengthURL(briefID), encoding: .utf8)).flatMap(Double.init)
        }

        private func store(_ temporary: URL, as briefID: String, duration: Double) throws {
            let files = FileManager.default
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = fileURL(briefID)
            try? files.removeItem(at: file)
            try files.moveItem(at: temporary, to: file)
            try String(duration).write(to: lengthURL(briefID), atomically: true, encoding: .utf8)
        }
    }
}
