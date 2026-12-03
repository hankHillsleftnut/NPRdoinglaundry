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
import Speech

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
        /// The mic is worth offering: this phone can recognise speech by itself, or could if the person allowed it
        /// (never when Screen Time or a profile restricts it: that is not theirs to change).
        var canListen: Bool { get }
        /// The live voice level, 0...1, while the mic is open; nil otherwise.
        var level: Double? { get }
        /// iOS is asking for the mic or speech recognition right now (its prompt makes the app inactive).
        var isAskingAccess: Bool { get }
        func listen() -> AsyncStream<JournalHeard>
        /// The person is done (the mic again): no more sound is taken, the words still on their way are waited
        /// for (briefly), then the ear closes as `.quiet`.
        func finish()
        /// Closes the ear now, without a `.closed`: the box already knows. Words still on their way are lost.
        func stop()
    }

    /// The recogniser's words, read as one turn.
    enum JournalTranscript {
        /// On-device recognition can start its transcription over after a pause: the next partial holds only the
        /// new phrase. That is told from a revision (which keeps most of its words) by a phrase of three words or
        /// more shrinking to half or less with a new first word. The old words are then kept, not replaced.
        static func restarted(from old: [String], to new: [String]) -> Bool {
            old.count >= 3 && !new.isEmpty && new.count * 2 <= old.count && new.first != old.first
        }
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
    private var drain: Task<Void, Never>?
    private var generation = 0
    private var started = false
    private var finishing = false
    /// Earlier phrases of this turn the recogniser has let go of (a final result, or a restart after a pause).
    private var committed: [String] = []
    /// The phrase the recogniser is on now.
    private var words: [String] = []
    private(set) var isAskingAccess = false
    /// Speech recognition is restricted (Screen Time, a profile): the person can't turn it on (the tests' seam).
    private let isRestricted: @MainActor () -> Bool

    init(
        recognizer: any Platform.Speech.Recognizing,
        clock: any Clock<Duration> = ContinuousClock(),
        isRestricted: @escaping @MainActor () -> Bool = { SFSpeechRecognizer.authorizationStatus() == .restricted },
        routeChanges: @escaping @MainActor () -> AsyncStream<Void> = LiveJournalEar.systemRouteChanges
    ) {
        self.recognizer = recognizer
        self.clock = clock
        self.isRestricted = isRestricted
        self.routeChanges = routeChanges
    }

    var canListen: Bool {
        recognizer.availability == .available || (recognizer.isDenied && !isRestricted())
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

    /// Asks for the mic and speech recognition if it has to. Returns why the ear can't open, or nil when it can.
    private func refusal() async -> Flows.JournalEarClosed? {
        if recognizer.isDenied {
            // restricted is not the person's to change: no way to Settings is offered for it
            return isRestricted() ? .unavailable : .refused
        }
        guard recognizer.availability == .available else { return .unavailable }
        isAskingAccess = true
        let access = await recognizer.requestAccess()
        isAskingAccess = false
        return access == .allowed && recognizer.availability == .available ? nil : .refused
    }

    private func run(_ current: Int) async {
        let refused = await refusal()
        guard generation == current, !Task.isCancelled else { return }
        if let refused {
            close(refused, current)
            return
        }
        started = true
        watchRoute(current)
        watchQuiet(current, for: Flows.JournalVoiceTiming.silence)
        for await transcript in recognizer.transcribe() {
            guard generation == current, !Task.isCancelled else { return }
            switch transcript {
            case let .partial(heard, final):
                if take(heard, final: final), !finishing {
                    watchQuiet(current, for: Flows.JournalVoiceTiming.quietAfterWords)
                }
                if finishing, final {
                    close(.quiet, current)
                    return
                }
            case .ended:
                close(finishing ? .quiet : .interrupted, current)
                return
            }
        }
        // the recogniser's stream ended by itself: the engine is gone, so the ear is too
        guard generation == current, !Task.isCancelled else { return }
        close(finishing ? .quiet : .interrupted, current)
    }

    /// Takes one partial result into the turn and tells the box. Returns whether the words changed: the same
    /// words again (a recogniser re-reading a hum) never hold the ear open.
    private func take(_ heard: [String], final: Bool) -> Bool {
        if Flows.JournalTranscript.restarted(from: words, to: heard) {
            committed += words
            words = []
        }
        let changed = heard != words
        words = heard
        if changed {
            continuation?.yield(.words(committed + heard))
        }
        if final {
            // the recogniser has let go of this phrase: whatever it says next is new words
            committed += heard
            words = []
        }
        return changed
    }

    func finish() {
        guard continuation != nil, !finishing else { return }
        let current = generation
        guard started else {
            close(.quiet, current)
            return
        }
        finishing = true
        quiet?.cancel()
        quiet = nil
        recognizer.finish()
        let clock = clock
        drain = Task { [weak self] in
            do {
                try await clock.sleep(for: VoiceTiming.finalResultWait)
            } catch { return }
            guard let self, generation == current, !Task.isCancelled else { return }
            close(.quiet, current)
        }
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
        drain?.cancel()
        drain = nil
        route?.cancel()
        route = nil
        reading?.cancel()
        reading = nil
        if started {
            recognizer.stop()
        }
        started = false
        finishing = false
        isAskingAccess = false
        committed = []
        words = []
        continuation?.finish()
        continuation = nil
    }

    /// The system's route changes, only the ones that end listening.
    nonisolated static func systemRouteChanges() -> AsyncStream<Void> {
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
