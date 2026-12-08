//
//  StoryCallback.swift
//  Getting ready's "call me back" (founder, 7 Dec: the dreaming step promises a call back instead of a wait). The
//  page asks iOS once, the first time the person taps the button (the reason is the button itself), then the
//  person leaves. From then on the callback watches the first episode the way the page did (`Flows.FirstEpisode`)
//  and, once it is made, sends one local notification: "your first story is ready.", with one line about what Retro learned
//  (`StoryCallback+Line.swift`). Never twice: the person's flags keep
//  that it went, across launches. Never without permission. Titles are the person's: nothing here logs.
//
import Foundation
import Observation

extension Flows {
    /// What iOS says about notifications for this app.
    enum NotificationPermission: Equatable, Sendable {
        /// Never asked: the button asks.
        case notDetermined
        /// Allowed (also provisional and ephemeral).
        case granted
        /// Said no, or turned off in Settings: the button just lets the person go.
        case denied
    }

    /// Local notifications, as the callback uses them. The system's lives in `SystemNotifier`; tests fake it.
    @MainActor
    protocol Notifying: AnyObject {
        func permission() async -> NotificationPermission
        /// Asks iOS once; true when allowed.
        @discardableResult
        func requestPermission() async -> Bool
        /// One notification under `id` (a second with the same id replaces it); `after` nil is now.
        func schedule(id: String, title: String, body: String, after: TimeInterval?) async
    }

    /// The two facts the callback keeps per person: asked for, and sent. `Store.PersonFlags` keeps them.
    protocol CallbackMarks: AnyObject, Sendable {
        func callbackArmed() async -> Bool
        func markCallbackArmed() async
        func callbackSent() async -> Bool
        /// False when nothing was written: then nothing is sent either, so a closed store never sends twice.
        func markCallbackSent() async -> Bool
    }

    /// What getting ready's "call me back" does. The page reads the permission, asks for it, and arms the callback.
    @MainActor
    protocol StoryCallback: AnyObject {
        func permission() async -> NotificationPermission
        func requestPermission() async
        /// The person chose to be called back: watch, and notify once when the first story is ready. `answers` are
        /// their onboarding answers, for the notification's line (kept in memory only, never logged).
        func arm(answers: [Flows.QuestionKey: String])
    }
}

/// No callback: previews and the sample flow. It never asks iOS and never sends.
@MainActor
final class NoStoryCallback: Flows.StoryCallback {
    /// Nonisolated, so it can be a default argument.
    nonisolated init() {}

    func permission() async -> Flows.NotificationPermission {
        .denied
    }

    func requestPermission() async {}
    func arm(answers _: [Flows.QuestionKey: String]) {}
}

/// The live callback on the first-episode seam, the person's flags and the system's notifications.
@MainActor
final class LiveStoryCallback: Flows.StoryCallback {
    /// One id: a second schedule replaces the first, never a second banner.
    static let notificationID = "retrospect.first-story"
    /// How often the watch asks while the app is up (the page asked every 10 s; nobody is looking now).
    static let watchEvery: Duration = .seconds(30)
    /// DEBUG `-CallbackSoon`: the notification arrives this long after "call me back", for filming.
    static let soonAfter: TimeInterval = 8

    private let episode: any Flows.FirstEpisode
    private let marks: any Flows.CallbackMarks
    private let notifier: any Flows.Notifying
    private let clock: any Clock<Duration>
    /// DEBUG only (`-CallbackSoon`): skip the watch and send `soonAfter` seconds after arming.
    private let soon: Bool
    private var watch: Task<Void, Never>?
    /// The person's answers, from `arm`, for the line; empty after a relaunch (then the story's title or the plain line).
    private var answers: [Flows.QuestionKey: String] = [:]
    private var stopped = false

    init(
        episode: any Flows.FirstEpisode,
        marks: any Flows.CallbackMarks,
        notifier: any Flows.Notifying,
        clock: any Clock<Duration> = ContinuousClock(),
        soon: Bool = false
    ) {
        self.episode = episode
        self.marks = marks
        self.notifier = notifier
        self.clock = clock
        self.soon = soon
    }

    isolated deinit {
        watch?.cancel()
    }

    /// Whether DEBUG's `-CallbackSoon` is on; always false in Release.
    static var soonRequested: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-CallbackSoon")
        #else
        false
        #endif
    }

    // MARK: - Words (lowercase, the onboarding voice)

    static let title = "your first story is ready."

    /// What a first-episode state means for the callback: wait, send (with the title), or nothing is coming.
    enum Outcome: Equatable {
        case wait
        case ready(title: String?)
        case nothingComing
    }

    static func outcome(of state: Flows.FirstEpisodeState) -> Outcome {
        switch state {
        case .waiting: .wait
        case let .ready(_, title, _): .ready(title: title)
        case let .unavailable(title): .ready(title: title)
        case .quiet: .nothingComing
        }
    }

    // MARK: - Flows.StoryCallback

    func permission() async -> Flows.NotificationPermission {
        await notifier.permission()
    }

    func requestPermission() async {
        await notifier.requestPermission()
    }

    func arm(answers: [Flows.QuestionKey: String]) {
        guard !stopped else { return }
        self.answers = answers
        let marks = marks
        Task { await marks.markCallbackArmed() }
        if soon {
            let title = Self.title(of: episode.state)
            Task { await deliver(title: title, after: Self.soonAfter) }
            return
        }
        startWatching()
    }

    /// A launch with the callback asked for and not yet sent watches again (the app was closed meanwhile).
    func resume() async {
        guard await marks.callbackArmed(), await !marks.callbackSent() else { return }
        startWatching()
    }

    /// The person's stack is closing: no more asking, nothing sent.
    func stop() {
        stopped = true
        watch?.cancel()
        watch = nil
    }

    /// Asks the seam until the first story is made (then sends once) or nothing is coming; ends when stopped.
    func watchUntilReady() async {
        while !Task.isCancelled, !stopped {
            await episode.refresh()
            guard !Task.isCancelled, !stopped else { return }
            switch Self.outcome(of: episode.state) {
            case .wait:
                break
            case let .ready(title):
                await deliver(title: title, after: nil)
                return
            case .nothingComing:
                return
            }
            do {
                try await clock.sleep(for: Self.watchEvery)
            } catch {
                return
            }
        }
    }

    // MARK: - Private

    private static func title(of state: Flows.FirstEpisodeState) -> String? {
        if case let .ready(title) = outcome(of: state) {
            return title
        }
        return nil
    }

    private func startWatching() {
        guard watch == nil, !stopped else { return }
        watch = Task { [weak self] in
            await self?.watchUntilReady()
        }
    }

    /// Once, only with permission, and only after the sent mark is written.
    private func deliver(title: String?, after: TimeInterval?) async {
        guard !stopped, await notifier.permission() == .granted, await !marks.callbackSent(), await marks.markCallbackSent() else {
            return
        }
        await notifier.schedule(id: Self.notificationID, title: Self.title, body: Self.body(answers: answers, storyTitle: title), after: after)
    }
}
