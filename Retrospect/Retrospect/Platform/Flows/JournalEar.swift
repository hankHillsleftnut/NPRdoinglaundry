//
//  JournalEar.swift
//  F576 (founder, 3 Dec): the journal's message box listens. The ear is the phone's own: the same on-device
//  recogniser the first run uses (`Platform.Speech.Recognizer`: the mic through AVAudioEngine, words from the
//  Speech framework with `requiresOnDeviceRecognition`), so nothing spoken leaves the phone and no server door
//  is needed. The journal's ear is its own, simpler than the first run's (`LiveListening`): it never sends on a
//  pause. It hands the box the words so far, and closes by itself, keeping them, when the person goes quiet,
//  when nothing is said at all, on an interruption (a call, Siri) and when the audio route changes (headphones
//  in or out). The words only ever go to the box; the person sends them.
//
import AVFoundation
import Foundation

extension Flows {
    /// What the journal's ear tells the box.
    enum JournalHeard: Equatable, Sendable {
        /// The words of this turn so far, in order (the recogniser may still change the last ones).
        case words([String])
        /// The ear closed; whatever was heard stays in the box.
        case closed(JournalEarClosed)
    }

    enum JournalEarClosed: Equatable, Sendable {
        /// The person stopped talking, or never started.
        case quiet
        /// A call, Siri, a route change, or the recogniser giving up.
        case interrupted
        /// The mic or speech recognition is not allowed.
        case refused
        /// This phone can't turn speech into words right now.
        case unavailable
    }

    /// The journal's ear. `listen()` streams until it closes (always ending with `.closed`) or the box stops it.
    @MainActor
    protocol JournalEar: AnyObject {
        /// The mic is worth offering: this phone can recognise speech by itself, or could if it were allowed.
        var canListen: Bool { get }
        /// The live voice level, 0...1, while the mic is open; nil otherwise.
        var level: Double? { get }
        /// iOS is asking for the mic or speech recognition right now (its prompt makes the app inactive).
        var isAskingAccess: Bool { get }
        func listen() -> AsyncStream<JournalHeard>
        /// Closes the ear without a `.closed`: the box already knows.
        func stop()
    }

    /// When the journal's ear closes by itself.
    enum JournalVoiceTiming {
        /// Quiet after words. Journaling has thinking pauses, so this is the first run's mid-thought grace, and
        /// the mic is one tap away to carry on.
        static let quietAfterWords = VoiceTiming.graceAfterUnfinished
        /// Nothing said at all: the mic never stays open on a silent room.
        static let silence = VoiceTiming.silentNudgeAfter

        /// A route change that ends listening: a device arriving or leaving restarts the audio engine's input,
        /// so the tap is dead. A category change (the ear's own session starting) is not one.
        static func endsListening(routeChange reason: AVAudioSession.RouteChangeReason) -> Bool {
            reason == .oldDeviceUnavailable || reason == .newDeviceAvailable
        }
    }
}

/// The journal's ear on the phone's own recogniser.
@MainActor
final class LiveJournalEar: Flows.JournalEar {
    private let recognizer: any Platform.Speech.Recognizing
    private let clock: any Clock<Duration>
    /// Audio route changes that end listening, as they happen (the tests' seam).
    private let routeChanges: @MainActor () -> AsyncStream<Void>
    private var continuation: AsyncStream<Flows.JournalHeard>.Continuation?
    private var reading: Task<Void, Never>?
    private var quiet: Task<Void, Never>?
    private var route: Task<Void, Never>?
    private var generation = 0
    private var started = false
    private var words: [String] = []
    private(set) var isAskingAccess = false

    init(
        recognizer: any Platform.Speech.Recognizing,
        clock: any Clock<Duration> = ContinuousClock(),
        routeChanges: @escaping @MainActor () -> AsyncStream<Void> = LiveJournalEar.systemRouteChanges
    ) {
        self.recognizer = recognizer
        self.clock = clock
        self.routeChanges = routeChanges
    }

    var canListen: Bool {
        recognizer.availability == .available || recognizer.isDenied
    }

    var level: Double? {
        started ? recognizer.level : nil
    }

    func listen() -> AsyncStream<Flows.JournalHeard> {
        stop()
        let current = generation
        let (stream, continuation) = AsyncStream.makeStream(of: Flows.JournalHeard.self)
        self.continuation = continuation
        reading = Task { [weak self] in
            await self?.run(current)
        }
        return stream
    }

    private func run(_ current: Int) async {
        if recognizer.isDenied {
            close(.refused, current)
            return
        }
        guard recognizer.availability == .available else {
            close(.unavailable, current)
            return
        }
        isAskingAccess = true
        let access = await recognizer.requestAccess()
        guard generation == current, !Task.isCancelled else { return }
        isAskingAccess = false
        guard access == .allowed, recognizer.availability == .available else {
            close(.refused, current)
            return
        }
        started = true
        watchRoute(current)
        watchQuiet(current, for: Flows.JournalVoiceTiming.silence)
        for await transcript in recognizer.transcribe() {
            guard generation == current, !Task.isCancelled else { return }
            switch transcript {
            case let .partial(heard, _):
                // the same words again (a recogniser re-reading a hum) never hold the ear open
                guard heard != words else { continue }
                words = heard
                continuation?.yield(.words(heard))
                watchQuiet(current, for: Flows.JournalVoiceTiming.quietAfterWords)
            case .ended:
                close(.interrupted, current)
                return
            }
        }
        // the recogniser's stream ended by itself: the engine is gone, so the ear is too
        guard generation == current, !Task.isCancelled else { return }
        close(.interrupted, current)
    }

    /// Closes after `grace` of quiet, unless a voice is still at the mic (sound not yet turned into words).
    private func watchQuiet(_ current: Int, for grace: Duration) {
        quiet?.cancel()
        let clock = clock
        quiet = Task { [weak self] in
            do {
                try await clock.sleep(for: grace)
            } catch { return }
            guard let self, generation == current, !Task.isCancelled else { return }
            var held: Duration = .zero
            while recognizer.level > VoiceTiming.stillTalkingLevel, held < VoiceTiming.stillTalkingLongest {
                do {
                    try await clock.sleep(for: VoiceTiming.stillTalkingSlice)
                } catch { return }
                guard generation == current, !Task.isCancelled else { return }
                held += VoiceTiming.stillTalkingSlice
            }
            close(.quiet, current)
        }
    }

    private func watchRoute(_ current: Int) {
        let changes = routeChanges()
        route = Task { [weak self] in
            for await _ in changes {
                guard let self, generation == current, !Task.isCancelled else { return }
                close(.interrupted, current)
                return
            }
        }
    }

    private func close(_ reason: Flows.JournalEarClosed, _ current: Int) {
        guard generation == current else { return }
        let output = continuation
        continuation = nil
        stop()
        output?.yield(.closed(reason))
        output?.finish()
    }

    func stop() {
        generation += 1
        quiet?.cancel()
        quiet = nil
        route?.cancel()
        route = nil
        reading?.cancel()
        reading = nil
        if started {
            recognizer.stop()
        }
        started = false
        isAskingAccess = false
        words = []
        continuation?.finish()
        continuation = nil
    }

    /// The system's route changes, only the ones that end listening.
    static func systemRouteChanges() -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self)
        let observer = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { notification in
            guard let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
                  Flows.JournalVoiceTiming.endsListening(routeChange: reason) else { return }
            continuation.yield()
        }
        let token = RouteObserver(observer)
        continuation.onTermination = { _ in token.remove() }
        return stream
    }

    /// The notification observer, removed when its stream ends.
    private final class RouteObserver: @unchecked Sendable {
        private let observer: NSObjectProtocol

        init(_ observer: NSObjectProtocol) {
            self.observer = observer
        }

        func remove() {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}
