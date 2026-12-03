import Foundation
import Observation

extension Platform.Media {
    /// What the audio engine reports. The player's state comes only from these, never from the
    /// player's own commands: "playing" means the engine is producing sound.
    enum EngineEvent: Equatable, Sendable {
        case time(Double)
        case duration(Double)
        /// Asked to play, waiting for data.
        case buffering
        case playing
        case paused
        case ended
        /// The item can't be played (bad data, an expired link).
        case failed
    }

    /// The thing that makes sound: one item at a time. `AVPlayerEngine` is the real one; tests use a fake.
    @MainActor
    protocol Engine: AnyObject {
        var events: AsyncStream<EngineEvent> { get }
        /// Loads `url` paused at the start, replacing whatever was loaded (and its observers).
        func replaceItem(with url: URL)
        func play(rate: Double)
        func pause()
        func setRate(_ rate: Double)
        func seek(to seconds: Double) async
        /// Unloads the item and its observers.
        func clear()
        /// The system rebuilt its audio services: the old player is gone for good; make a new one (nothing loaded).
        func rebuildPlayer()
    }

    enum InterruptionEvent: Equatable, Sendable {
        case began
        case ended(shouldResume: Bool)
    }

    /// The audio session: how the app takes and gives up the speaker, and what interrupts it.
    @MainActor
    protocol AudioSession: AnyObject {
        /// Category `.playback`, mode `.spokenAudio`, the long-form route, never mixing with other audio.
        func prepare() throws
        func activate() throws
        /// Gives the session back, telling other apps they may resume.
        func deactivate()
        var interruptions: AsyncStream<InterruptionEvent> { get }
        /// The headphones (or other output) went away.
        var routeLosses: AsyncStream<Void> { get }
        var mediaServicesResets: AsyncStream<Void> { get }
    }

    /// Why audio could not be played, for the log (a count, never a title or an address).
    enum Trouble: Equatable, Sendable, CaseIterable {
        case sessionPrepare, sessionActivate, itemFailed, couldNotLoad
        /// P.load-audio (F113): why there was no audio to play, one case per cause, so "couldn't load" can be told apart
        /// The server's answer carried no audio link (no file for this item, or it could not sign one).
        case noAudioLink
        /// The item's own request failed (not offline, not signed out), so there was no answer to take a link from.
        case notFetched
        /// The link was about to run out and a new one could not be had.
        case linkNotRenewed
        /// The audio's address refused the download (a 4xx: the link ran out, or the file is not there).
        case downloadRefused
        /// The download failed some other way (the connection dropped, a 5xx, a cancelled transfer).
        case downloadFailed
        /// The download came back empty, or after sign-out: nothing was kept.
        case downloadEmpty
        /// The item is not one this player has audio for (not the brief on the phone, an unknown kind).
        case notPlayable
    }

    /// Posted by the journal's recorder when recording starts, so the player pauses first.
    static let recordingStarted = Notification.Name("com.shauryanarang.Retrospect.recordingStarted")

    /// The one player in the app (PLP.1a): `Flows.Playback` over an `Engine` and an `AudioSession`.
    ///
    /// Rules: the state is the engine's, never optimistic; the session is prepared before every play
    /// and given back after five minutes paused or on unload; a phone call or the headphones coming
    /// out pause it and nothing resumes it but the person's tap; a media-services reset rebuilds the
    /// item where it was. Everything it keeps is dropped on sign-out (`unload`).
    @MainActor @Observable
    final class LivePlayback: Flows.Playback {
        /// How long a pause lasts before the session is given back.
        static let sessionHold: Duration = .seconds(5 * 60)

        typealias Resolve = @Sendable (Flows.PlaybackItem, Double) async throws -> URL

        private(set) var item: Flows.PlaybackItem?
        private(set) var state: Flows.PlaybackState = .idle
        private(set) var position: Double = 0
        private(set) var duration: Double?
        var buffered: Double? {
            nil
        }

        var rate: Double {
            get {
                access(keyPath: \.rate)
                return storedRate
            }
            set {
                withMutation(keyPath: \.rate) { storedRate = min(max(newValue, 0.5), 2) }
                engine.setRate(storedRate)
                publish()
            }
        }

        /// The part playing now, from the position and the parts' starts.
        var currentPart: Int? {
            guard let parts = item?.parts, !parts.isEmpty else { return nil }
            return Self.part(at: position, in: parts)
        }

        @ObservationIgnored private var storedRate: Double = 1
        @ObservationIgnored private let engine: any Engine
        @ObservationIgnored private let session: any AudioSession
        @ObservationIgnored private let resolve: Resolve
        @ObservationIgnored private let log: any Platform.LogSink
        @ObservationIgnored private let clock: any Clock<Duration>
        @ObservationIgnored private var loadedURL: URL?
        @ObservationIgnored private var generation = 0
        @ObservationIgnored private var sessionActive = false
        @ObservationIgnored private var watching: [Task<Void, Never>] = []
        @ObservationIgnored private var release: Task<Void, Never>?
        /// A retry started by a tap on play after a failed or offline load; a pause or an unload cancels it.
        @ObservationIgnored private var retry: Task<Void, Never>?
        @ObservationIgnored private var recordingObserver: NSObjectProtocol?
        @ObservationIgnored private let notifications: NotificationCenter
        @ObservationIgnored private let nowPlaying: (any NowPlayingSink)?
        @ObservationIgnored private var lastPublished: NowPlayingInfo?

        init(
            engine: any Engine,
            session: any AudioSession,
            resolve: @escaping Resolve,
            log: any Platform.LogSink,
            clock: any Clock<Duration> = ContinuousClock(),
            notifications: NotificationCenter = .default,
            nowPlaying: (any NowPlayingSink)? = nil
        ) {
            self.engine = engine
            self.session = session
            self.resolve = resolve
            self.log = log
            self.clock = clock
            self.notifications = notifications
            self.nowPlaying = nowPlaying
            watch()
            recordingObserver = notifications.addObserver(forName: Platform.Media.recordingStarted, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.pauseForRecording() }
            }
        }

        isolated deinit {
            watching.forEach { $0.cancel() }
            release?.cancel()
            retry?.cancel()
            if let recordingObserver {
                notifications.removeObserver(recordingObserver)
            }
        }

        // MARK: Loading

        func load(_ item: Flows.PlaybackItem) async {
            generation += 1
            let mine = generation
            release?.cancel()
            engine.clear()
            loadedURL = nil
            self.item = item
            position = 0
            duration = item.durationSeconds
            state = .buffering
            do {
                let url = try await resolve(item, rate)
                guard mine == generation else { return }
                loadedURL = url
                engine.replaceItem(with: url)
                state = .paused
            } catch {
                guard mine == generation, !(error is CancellationError) else { return }
                if let failure = error as? Platform.Media.Source.Failure, failure == .offline {
                    state = .offline
                } else {
                    // the reason when the source knows it (never a title, an id or an address), else the bare fact
                    if case let .unavailable(reason)? = error as? Platform.Media.Source.Failure {
                        log.record(.playbackTrouble(reason))
                    } else {
                        log.record(.playbackTrouble(.couldNotLoad))
                    }
                    state = .failed(Flows.Failure(.unknown))
                }
            }
            publish()
        }

        /// Gives up the item and the session: nothing is loaded, nothing is audible. Sign-out, a stop.
        func unload() {
            generation += 1
            release?.cancel()
            retry?.cancel()
            engine.clear()
            loadedURL = nil
            item = nil
            state = .idle
            position = 0
            duration = nil
            deactivateSession()
            lastPublished = nil
            nowPlaying?.update(nil)
        }

        // MARK: Commands

        func play() {
            guard let item else { return }
            if loadedURL == nil {
                // Offline or failed earlier: a tap is a new try, of this item only. An unload (sign-out) or
                // another item before or during the try wins: nothing starts.
                let tapped = generation
                retry?.cancel()
                retry = Task {
                    guard tapped == generation else { return }
                    await load(item)
                    // a pause (the tease closing, say) while the retry loaded means the person no longer wants sound
                    if !Task.isCancelled, loadedURL != nil, generation == tapped + 1 {
                        start()
                    }
                }
                return
            }
            start()
        }

        func pause() {
            retry?.cancel()
            retry = nil
            engine.pause()
            if state == .playing || state == .buffering {
                state = .paused
            }
            holdSession()
            publish()
        }

        func seek(to seconds: Double) {
            guard loadedURL != nil else { return }
            let target = max(seconds, 0)
            if let duration, target >= duration {
                position = duration
                engine.pause()
                state = .ended
                holdSession()
                publish()
                return
            }
            position = target
            if state == .ended {
                state = .paused
            }
            publish()
            Task { await engine.seek(to: target) }
        }

        func skip(by seconds: Double) {
            seek(to: position + seconds)
        }

        /// The recorder is about to listen: stop talking. Never resumed by itself.
        func pauseForRecording() {
            guard state == .playing || state == .buffering else { return }
            pause()
        }

        // MARK: Private

        private func start() {
            do {
                try session.prepare()
            } catch {
                log.record(.playbackTrouble(.sessionPrepare))
                state = .failed(Flows.Failure(.unknown))
                publish()
                return
            }
            if !sessionActive {
                do {
                    try session.activate()
                    sessionActive = true
                } catch {
                    log.record(.playbackTrouble(.sessionActivate))
                    state = .failed(Flows.Failure(.unknown))
                    publish()
                    return
                }
            }
            release?.cancel()
            if state == .ended {
                position = 0
                let rate = rate
                Task {
                    await engine.seek(to: 0)
                    engine.play(rate: rate)
                }
                return
            }
            engine.play(rate: rate)
        }

        /// After a pause lasts, the session goes back so other apps' audio can return.
        private func holdSession() {
            release?.cancel()
            let clock = clock
            release = Task { [weak self] in
                try? await clock.sleep(for: Self.sessionHold)
                guard !Task.isCancelled else { return }
                self?.deactivateSession()
            }
        }

        private func deactivateSession() {
            guard sessionActive else { return }
            sessionActive = false
            session.deactivate()
        }

        private func watch() {
            let events = engine.events
            let interruptions = session.interruptions
            let routes = session.routeLosses
            let resets = session.mediaServicesResets
            let commands = nowPlaying?.commands
            watching = [
                Task { [weak self] in
                    guard let commands else { return }
                    for await command in commands {
                        self?.perform(command)
                    }
                },
                Task { [weak self] in
                    for await event in events {
                        self?.handle(event)
                    }
                },
                Task { [weak self] in
                    // a call (or Siri, an alarm) pauses; the end of it never resumes by itself
                    for await event in interruptions where event == .began {
                        self?.interrupted()
                    }
                },
                Task { [weak self] in
                    for await _ in routes {
                        self?.pauseForRecording()
                    }
                },
                Task { [weak self] in
                    for await _ in resets {
                        await self?.rebuild()
                    }
                },
            ]
        }

        /// A lock-screen or Control Center control. After an unload nothing is loaded and nothing happens.
        private func perform(_ command: RemoteCommand) {
            guard item != nil else { return }
            switch command {
            case .play: play()
            case .pause: pause()
            case .toggle:
                if state == .playing || state == .buffering {
                    pause()
                } else {
                    play()
                }
            case .skipBack: skip(by: -SystemNowPlaying.skipBackSeconds)
            case .skipForward: skip(by: SystemNowPlaying.skipForwardSeconds)
            case let .seek(seconds): seek(to: seconds)
            }
        }

        /// Tells the system what plays, once per change (not on every time tick: the system moves the elapsed time on from
        /// the rate). The same words again are not sent twice.
        private func publish() {
            guard let nowPlaying else { return }
            let info = NowPlayingInfo.make(
                item: item, state: state, position: position, duration: duration, currentPart: currentPart, rate: rate
            )
            guard info != lastPublished else { return }
            lastPublished = info
            nowPlaying.update(info)
        }

        private func handle(_ event: EngineEvent) {
            guard loadedURL != nil else { return }
            switch event {
            case let .time(seconds):
                let previousPart = currentPart
                position = seconds
                if currentPart != previousPart {
                    publish()
                }
            case let .duration(seconds):
                duration = seconds
                publish()
            case .buffering, .playing, .paused:
                handleTimeControl(event)
                publish()
            case .ended:
                if let duration {
                    position = duration
                }
                state = .ended
                holdSession()
                publish()
            case .failed:
                log.record(.playbackTrouble(.itemFailed))
                state = .failed(Flows.Failure(.unknown))
                holdSession()
                publish()
            }
        }

        /// The engine's own word on whether it is waiting, producing sound or stopped.
        private func handleTimeControl(_ event: EngineEvent) {
            switch event {
            case .buffering:
                if state != .ended {
                    state = .buffering
                }
            case .playing:
                state = .playing
            default:
                // The engine stopped by itself (headphones out, a call whose own event comes later):
                // paused, and the session goes back if it stays that way.
                if state == .playing || state == .buffering {
                    state = .paused
                    holdSession()
                }
            }
        }

        /// A call (or Siri, an alarm) took the audio: paused, and iOS has already taken the session,
        /// so the next tap activates it again. Whatever the engine said first.
        private func interrupted() {
            pauseForRecording()
            release?.cancel()
            release = nil
            sessionActive = false
        }

        /// The system rebuilt its audio services: the item goes back where it was, paused.
        private func rebuild() async {
            guard let item, loadedURL != nil else { return }
            let at = position
            sessionActive = false
            engine.rebuildPlayer()
            let before = generation
            await load(item)
            // Another item (or an unload) landed during the load: it is not this item's position to restore.
            guard loadedURL != nil, generation == before + 1 else { return }
            position = at
            publish()
            await engine.seek(to: at)
        }

        /// The last part that starts at or before `seconds` (parts are in order).
        static func part(at seconds: Double, in parts: [Flows.PlaybackItem.Part]) -> Int? {
            var low = 0
            var high = parts.count - 1
            var found: Int?
            while low <= high {
                let middle = (low + high) / 2
                if parts[middle].startSeconds <= seconds {
                    found = middle
                    low = middle + 1
                } else {
                    high = middle - 1
                }
            }
            return found.map { parts[$0].id }
        }
    }
}

extension Platform.Media.Trouble {
    /// Why there was no audio to play (P.load-audio), for the log: a fixed phrase per cause, never an id, a title or
    /// an address. Empty for the troubles that are not about missing audio.
    var noAudioWords: String {
        switch self {
        case .noAudioLink: "the answer carried no audio link"
        case .notFetched: "the item's request failed"
        case .linkNotRenewed: "the link was running out and could not be renewed"
        case .downloadRefused: "the download was refused (the link ran out or the file is missing)"
        case .downloadFailed: "the download failed"
        case .downloadEmpty: "the download was empty or arrived after sign-out"
        case .notPlayable: "this item is not one the player can fetch"
        case .sessionPrepare, .sessionActivate, .itemFailed, .couldNotLoad: ""
        }
    }
}
