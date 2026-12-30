import Foundation

extension Platform.Diagnostics {
    /// Sends the events the recorder already keeps to `POST /v2/events` (contract 00 §5b), so we can see where
    /// people start and where they stop. It adds no events of its own and no second list of ids: it takes what
    /// `Recorder` has waiting (`Recorder+Unsent.swift`) and hands it to the door.
    ///
    /// The rules, in one place:
    ///   - only while someone is signed in, and only while "help improve retro" is on;
    ///   - calmly: a batch when enough have gathered (no more often than `pause`), and what is left when the app
    ///     goes to the background. Never more than `mostAMinute` or `mostADay` batches, under the door's 6 and 200;
    ///   - at most once: a batch is taken out of the recorder before it is sent, so a failure loses it and nothing
    ///     is ever sent twice. Failures are silent;
    ///   - `keeping: false` stops everything until the next launch;
    ///   - a batch taken under one person is dropped, not sent, if that person has gone by the time it leaves.
    actor UsageSender {
        enum Moment: Sendable {
            /// Enough events have gathered while the app is in use.
            case gathered
            /// The app is going to the background: it may not come back.
            case leaving
        }

        /// The least time between two batches sent because events gathered.
        static let pause: TimeInterval = 60
        /// The door allows 6 a minute and 200 a day; the app stays under both.
        static let mostAMinute = 4
        static let mostADay = 150
        /// The most batches sent as the app leaves: everything the recorder can hold (`Recorder.unsentCap`).
        static let mostLeaving = 3

        private let recorder: Recorder
        private let backend: any Backend.Sending
        /// The signed-in person's id; nil while nobody is signed in.
        private let person: @Sendable () async -> String?
        private let isOnline: @Sendable () async -> Bool
        private let now: @Sendable () -> Date
        /// One opening of the app (the contract's `sessionId`): made here, never stored.
        let sessionID = UUID()

        /// "help improve retro", as the switch last said.
        private(set) var sharing: Bool
        /// The server said it is not keeping events: nothing more is sent until the next launch.
        private(set) var stopped = false
        /// The send in progress; the next one waits for it, so batches leave one after another.
        private var current: Task<Void, Never>?
        /// When each batch of the last day left, oldest first.
        private var sentAt: [Date] = []
        private var listening = false

        init(
            recorder: Recorder,
            backend: any Backend.Sending,
            sharing: Bool,
            person: @escaping @Sendable () async -> String?,
            isOnline: @escaping @Sendable () async -> Bool = { true },
            now: @escaping @Sendable () -> Date = { Date() }
        ) {
            self.recorder = recorder
            self.backend = backend
            self.sharing = sharing
            self.person = person
            self.isOnline = isOnline
            self.now = now
        }

        /// Starts listening for "enough have gathered"; asking again changes nothing. The app's sender starts when it
        /// is built with the switch on, and when the switch is turned on.
        func start() async {
            guard !listening else { return }
            listening = true
            await recorder.whenGathered { [weak self] in
                Task { await self?.send(at: .gathered) }
            }
        }

        /// The switch moved. Off: nothing is sent from now on and what was waiting is dropped at once.
        func setSharing(_ sharing: Bool) async {
            self.sharing = sharing
            await recorder.setKeepsUnsent(sharing && !stopped)
            if sharing {
                await start()
            }
        }

        /// Sends what is waiting, if this is a moment to: one batch when events gathered, up to `mostLeaving` when
        /// the app leaves. Returns when the batches have been answered or lost. Never throws, never retries.
        func send(at moment: Moment) async {
            let previous = current
            let task = Task {
                await previous?.value
                await self.sendNow(moment)
            }
            current = task
            await task.value
        }

        private func sendNow(_ moment: Moment) async {
            guard sharing, !stopped, mayLeaveNow(moment), let sender = await person(), await isOnline() else { return }
            var batches = moment == .leaving ? Self.mostLeaving : 1
            while batches > 0, sharing, !stopped, mayLeaveNow(moment) {
                batches -= 1
                let (events, generation) = await recorder.takeUnsent(upTo: Backend.Endpoints.SendEvents.mostEvents)
                // Forgotten from here on: whatever happens next, these events are never sent again.
                guard !events.isEmpty else { return }
                // Someone signed out, or someone else signed in, between the taking and now: the batch is dropped.
                guard sharing, generation == recorder.generation, await person() == sender else { return }
                sentAt.append(now())
                do {
                    let answer = try await backend.send(Backend.Endpoints.SendEvents(sessionID: sessionID, events: events))
                    if !answer.keeping {
                        stopped = true
                        await recorder.setKeepsUnsent(false)
                    }
                } catch {
                    // Lost, on purpose: a refused, limited or unreachable batch is not worth a second send.
                    return
                }
            }
        }

        /// Whether another batch may leave now: under the minute's and the day's counts, and, for a gathered
        /// batch, at least `pause` after the last one.
        private func mayLeaveNow(_ moment: Moment) -> Bool {
            let now = now()
            sentAt.removeAll { now.timeIntervalSince($0) >= 24 * 60 * 60 }
            guard sentAt.count < Self.mostADay, sentAt.count(where: { now.timeIntervalSince($0) < 60 }) < Self.mostAMinute else {
                return false
            }
            if moment == .gathered, let last = sentAt.last, now.timeIntervalSince(last) < Self.pause {
                return false
            }
            return true
        }
    }
}

extension Platform.Diagnostics {
    /// "help improve retro" (settings › privacy): whether the app sends which pages were opened and which buttons
    /// were tapped. On unless the person turned it off; kept on the phone, so it holds signed out too.
    enum UsagePreference {
        /// The `UserDefaults` key the switch is stored under.
        static let key = "diagnostics.helpImproveRetro"
        static let defaultValue = true

        static func isOn(in defaults: UserDefaults = .standard) -> Bool {
            defaults.object(forKey: key) as? Bool ?? defaultValue
        }
    }
}
