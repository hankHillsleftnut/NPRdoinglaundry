//
//  CaptureController.swift
//  L-live (change 53, F163): one recording at a time, from the Action button, the Control, a
//  shortcut or the app. It runs the capture Live Activity through its states (recording →
//  processing → filed or saved), turns the audio into words on the phone, and hands the note to
//  the journal (`LiveJournalData.sendVoice`, the outbox). A note that finishes while nobody is
//  signed in (or before the journal is up) waits on the phone and is handed over later.
//  The intents reach it through `CaptureBridge`, set once at launch.
//
import ActivityKit
import AVFoundation
import Foundation
import Observation
import Speech
import UIKit

extension Platform.Capture {
    /// A finished recording waiting for the journal.
    struct PendingNote: Codable, Equatable, Sendable {
        let transcript: String
        let recordingPath: String
        let durationSeconds: Double
    }

    @MainActor @Observable
    final class Controller {
        static let shared = Controller()

        enum Phase: Equatable {
            case idle
            case recording(startedAt: Date, route: CaptureRoute)
            case finishing
        }

        private(set) var phase: Phase = .idle
        /// The last thing that happened, for the in-app capture strip.
        private(set) var lastState: CaptureActivityAttributes.ContentState?

        /// Hands a note to the journal; false when nobody can take it yet (it waits on the phone).
        @ObservationIgnored var deliver: ((Flows.Journal.VoiceNote) async -> Bool)?
        @ObservationIgnored private var recorder: AVAudioRecorder?
        @ObservationIgnored private var fileURL: URL?
        @ObservationIgnored private var activity: Activity<CaptureActivityAttributes>?
        @ObservationIgnored private var capTask: Task<Void, Never>?
        @ObservationIgnored private var interruption: NSObjectProtocol?
        @ObservationIgnored private var flushing: Task<Void, Never>?
        @ObservationIgnored private let defaults: UserDefaults
        static let pendingKey = "capture.pending.v1"

        /// Starts the slip; throws when iOS refuses ("Target is not foreground"). Replaced in tests.
        @ObservationIgnored var requestActivity: (CaptureActivityAttributes, ActivityContent<CaptureActivityAttributes.ContentState>) throws
            -> Activity<CaptureActivityAttributes> = { try Activity.request(attributes: $0, content: $1, pushType: nil) }
        /// Whether the mic is allowed. Replaced in tests.
        @ObservationIgnored var recordPermission: () -> AVAudioApplication.recordPermission = { AVAudioApplication.shared.recordPermission }
        /// Why the last slip didn't start (for the attempt log).
        @ObservationIgnored private var slipRefusal: String?
        /// How long after an intent returns the app starts a recording that has no slip.
        static let afterIntentDelay: Duration = .milliseconds(300)

        init(defaults: UserDefaults = .standard) {
            self.defaults = defaults
        }

        /// Called once at launch: the intents' way in.
        func connect() {
            CaptureBridge.begin = { [weak self] route in try await self?.begin(route) }
            CaptureBridge.finish = { [weak self] in await self?.finish() }
            CaptureBridge.beginAfterIntent = { [weak self] route in
                Task { @MainActor in
                    // the intent has returned by the time the mic comes on
                    try? await Task.sleep(for: Self.afterIntentDelay)
                    try? await self?.begin(route, afterIntent: true)
                }
            }
            #if DEBUG
            // LA0 (F272): the test build's settings switch forces a route
            CaptureRouteChoice.read = { UserDefaults.standard.string(forKey: CaptureRouteChoice.key).flatMap(CaptureRouteChoice.init(rawValue:)) ?? .auto }
            #endif
        }

        // MARK: Start

        /// `afterIntent`: the app starting by itself once an intent has returned, where a missing slip is allowed.
        func begin(_ route: CaptureRoute, afterIntent: Bool = false) async throws {
            let locked = !UIApplication.shared.isProtectedDataAvailable
            guard phase == .idle else {
                log(route, locked, .busy, nil)
                // a second press while recording stops it (spec §3: "Action button again")
                if case .recording = phase {
                    await finish()
                }
                return
            }
            guard await micAllowed(asking: route == .app || route == .inApp || route == .dynamicForeground) else {
                log(route, locked, .noMicPermission, nil)
                showFailure(route)
                throw CaptureStartError.micNotAllowed
            }
            // Apple: an audio-recording intent starts its Live Activity when the recording begins, or the
            // recording is stopped. So the slip goes up first, then the mic.
            let started = Date()
            show(CaptureActivityAttributes.ContentState(phase: .recording, startedAt: started), route: route)
            // 16 Nov crash: inside a recording intent the mic never comes on without the slip, or iOS ends the app
            if activity == nil, route != .inApp, !afterIntent {
                let detail = slipRefusal ?? "no live activity"
                log(route, locked, .noLiveActivity, detail)
                lastState = nil
                throw CaptureStartError.noLiveActivity(detail)
            }
            let url = Self.newFileURL()
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playAndRecord, mode: .spokenAudio, options: Self.sessionOptions)
                try session.setActive(true)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let recorder = try AVAudioRecorder(url: url, settings: Self.settings)
                guard recorder.record() else { throw CaptureStartError.micUnavailable("record() refused") }
                self.recorder = recorder
            } catch {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                let detail = (error as NSError).localizedDescription
                log(route, locked, .refusedMic, detail)
                await withdraw()
                showFailure(route)
                throw CaptureStartError.micUnavailable(detail)
            }
            fileURL = url
            phase = .recording(startedAt: started, route: route)
            watchInterruptions()
            capTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(CaptureCopy.recordingCap))
                guard !Task.isCancelled else { return }
                await self?.finish()
            }
            let fellBack = route == .dynamicForeground || route == .app ? CaptureBridge.fallbackReason : nil
            CaptureBridge.fallbackReason = nil
            log(route, locked, .recording, activity == nil ? "no live activity" : fellBack)
        }

        /// The slip that went up for a recording that never started comes down at once.
        private func withdraw() async {
            await activity?.end(nil, dismissalPolicy: .immediate)
            activity = nil
            lastState = nil
        }

        // MARK: Stop

        func finish() async {
            guard case let .recording(started, route) = phase, let recorder, let fileURL else { return }
            phase = .finishing
            capTask?.cancel()
            let length = recorder.currentTime > 0 ? recorder.currentTime : Date().timeIntervalSince(started)
            recorder.stop()
            self.recorder = nil
            stopWatchingInterruptions()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)

            var state = CaptureActivityAttributes.ContentState(phase: .processing, startedAt: started, length: length)
            await update(state)
            let processingSince = Date()

            // words on the phone, but never longer than the processing limit (then "saved")
            let words = await Self.withLimit(CaptureCopy.processingLimit) { await Transcriber.transcribe(fileURL) }
            let transcript = words.flatMap { $0 }.flatMap { $0.isEmpty ? nil : $0 } ?? Transcriber.fallback(length: length)
            let note = PendingNote(transcript: transcript, recordingPath: Self.relativePath(fileURL), durationSeconds: length)
            let handed = await hand(note)

            // "Retro recorded this thought" stays long enough to be read, even when the words come back at once
            let shown = Date().timeIntervalSince(processingSince)
            if shown < CaptureCopy.processingDwell {
                try? await Task.sleep(for: .seconds(CaptureCopy.processingDwell - shown))
            }
            // a note nobody took is on the phone, not in the journal: the slip says so (no place, no "journal")
            let label = handed ? words.flatMap { $0 }.flatMap(LabelStub.label(for:)) : nil
            state.phase = Self.ending(handed: handed, label: label)
            state.label = label
            await update(state)
            // an ended activity leaves the island at once, so the stamp stays live there for a moment first
            try? await Task.sleep(for: .seconds(CaptureCopy.islandStamp))
            await activity?.end(
                ActivityContent(state: state, staleDate: nil, relevanceScore: CaptureCopy.relevance),
                dismissalPolicy: .after(Date().addingTimeInterval(CaptureCopy.linger))
            )
            activity = nil
            log(route, !UIApplication.shared.isProtectedDataAvailable, handed ? (label == nil ? .saved : .filed) : .keptOnPhone, label)
            self.fileURL = nil
            phase = .idle
        }

        // MARK: The journal

        /// How the slip ends: under a place, in the journal, or (nobody took it) kept on the phone.
        static func ending(handed: Bool, label: String?) -> CaptureActivityAttributes.ContentState.Phase {
            guard handed else { return .kept }
            return label == nil ? .saved : .filed
        }

        /// Hands every waiting note over, oldest first; stops at the first one nobody takes.
        /// One flush at a time: the shell's launch flush and a finishing recording never hand the same
        /// note twice. A call that arrives during a flush waits for it, then runs its own.
        func flushPending() async {
            while let running = flushing {
                await running.value
            }
            // the task clears `flushing` itself, before it completes, so a waiter never sees a finished one
            let task = Task { @MainActor [weak self] in
                await self?.handWaiting()
                self?.flushing = nil
            }
            flushing = task
            await task.value
        }

        /// Reads the list afresh each turn and takes out only the note just delivered, so one appended
        /// meanwhile is neither dropped nor handed twice.
        private func handWaiting() async {
            while let first = pending.first, let deliver {
                let note = Flows.Journal.VoiceNote(transcript: first.transcript, recordingPath: first.recordingPath, durationSeconds: first.durationSeconds)
                guard await deliver(note) else { break }
                var waiting = pending
                if let index = waiting.firstIndex(of: first) {
                    waiting.remove(at: index)
                }
                pending = waiting
            }
        }

        private func hand(_ note: PendingNote) async -> Bool {
            pending.append(note)
            await flushPending()
            return !pending.contains(note)
        }

        var pending: [PendingNote] {
            get {
                guard let data = defaults.data(forKey: Self.pendingKey) else { return [] }
                return (try? JSONDecoder().decode([PendingNote].self, from: data)) ?? []
            }
            set {
                defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.pendingKey)
            }
        }

        // MARK: The Live Activity

        private func show(_ state: CaptureActivityAttributes.ContentState, route: CaptureRoute) {
            lastState = state
            slipRefusal = nil
            guard ActivityAuthorizationInfo().areActivitiesEnabled else {
                slipRefusal = "live activities are off"
                return
            }
            let content = ActivityContent(
                state: state,
                staleDate: state.startedAt.addingTimeInterval(CaptureCopy.recordingCap + CaptureCopy.processingLimit),
                relevanceScore: CaptureCopy.relevance
            )
            do {
                activity = try requestActivity(CaptureActivityAttributes(route: route.rawValue), content)
            } catch {
                slipRefusal = (error as NSError).localizedDescription
            }
        }

        /// A press that couldn't record says so: in the app, and on the lock screen when no fallback
        /// follows (route A forced by the LA0 switch; otherwise B and C take over in the app).
        private func showFailure(_ route: CaptureRoute) {
            let state = CaptureActivityAttributes.ContentState(phase: .failed, startedAt: Date())
            lastState = state
            let content = ActivityContent(state: state, staleDate: nil, relevanceScore: CaptureCopy.relevance)
            let background = route == .background || route == .control
            guard background, CaptureRouteChoice.current == .a, ActivityAuthorizationInfo().areActivitiesEnabled,
                  let failed = try? Activity.request(attributes: CaptureActivityAttributes(route: route.rawValue), content: content, pushType: nil)
            else { return }
            Task {
                await failed.end(content, dismissalPolicy: .after(Date().addingTimeInterval(CaptureCopy.processingLimit)))
            }
        }

        private func update(_ state: CaptureActivityAttributes.ContentState) async {
            lastState = state
            let stale = state.phase == .processing ? Date().addingTimeInterval(CaptureCopy.processingLimit + 30) : nil
            await activity?.update(ActivityContent(state: state, staleDate: stale, relevanceScore: CaptureCopy.relevance))
        }

        // MARK: Pieces

        /// Asks for the mic and speech once, in the app, if neither was asked yet (never re-asks after a no).
        func askForMicOnce() async {
            guard recordPermission() == .undetermined else { return }
            _ = await micAllowed(asking: true)
        }

        private func micAllowed(asking: Bool) async -> Bool {
            switch recordPermission() {
            case .granted: return true
            case .denied: return false
            case .undetermined:
                guard asking else { return false }
                let granted = await AVAudioApplication.requestRecordPermission()
                if granted, SFSpeechRecognizer.authorizationStatus() == .notDetermined {
                    _ = await withCheckedContinuation { continuation in
                        SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
                    }
                }
                return granted
            @unknown default: return false
            }
        }

        private func watchInterruptions() {
            interruption = NotificationCenter.default
                .addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                    let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init(rawValue:))
                    guard type == .began else { return }
                    // a call or Siri: stop, and keep what was said
                    Task { @MainActor in await self?.finish() }
                }
        }

        private func stopWatchingInterruptions() {
            if let interruption {
                NotificationCenter.default.removeObserver(interruption)
            }
            interruption = nil
        }

        private func log(_ route: CaptureRoute, _ locked: Bool, _ outcome: Attempt.Outcome, _ detail: String?) {
            log(route.rawValue, locked, outcome, detail)
        }

        private func log(_ route: String, _ locked: Bool, _ outcome: Attempt.Outcome, _ detail: String?) {
            AttemptLog.append(Attempt(at: Date(), route: route, locked: locked, outcome: outcome, detail: detail), to: defaults)
        }

        static var sessionOptions: AVAudioSession.CategoryOptions {
            if #available(iOS 26.0, *) {
                return [.allowBluetoothHFP, .defaultToSpeaker]
            }
            return [.defaultToSpeaker]
        }

        static let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ]

        static var documents: URL {
            FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        }

        static func newFileURL() -> URL {
            documents.appendingPathComponent("voice", isDirectory: true).appendingPathComponent("\(UUID().uuidString.lowercased()).m4a")
        }

        /// The note keeps its path relative to the documents folder (Journal.VoiceNote).
        static func relativePath(_ url: URL) -> String {
            let base = documents.standardizedFileURL.path
            let path = url.standardizedFileURL.path
            return path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : url.lastPathComponent
        }

        /// Runs `work`, giving up after `seconds` (nil). The work is cancelled when it loses.
        static func withLimit<T: Sendable>(_ seconds: TimeInterval, _ work: @escaping @Sendable () async -> T) async -> T? {
            await withTaskGroup(of: T?.self) { group in
                group.addTask { await work() }
                group.addTask {
                    try? await Task.sleep(for: .seconds(seconds))
                    return nil
                }
                let first: T? = await group.next().flatMap { $0 }
                group.cancelAll()
                return first
            }
        }
    }
}
