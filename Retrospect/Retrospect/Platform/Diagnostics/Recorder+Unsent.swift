import Foundation

/// The events waiting for `POST /v2/events` (contract 00 §5b): the same events the rings keep for "send a report",
/// held a second time in memory until `UsageSender` takes them. Only events wait here (screens, sheets, controls
/// and the rest of `Event`): requests, failures and crashes go in a report someone chooses to send, never here.
///
/// At most once: `takeUnsent` forgets what it hands over. Sign-out (`detach`) empties the list, so an event
/// recorded under one person is never sent with the next person's token. Nothing is written to disk: an app that
/// is killed loses what was waiting, which is a few events and never a wrong count.
extension Platform.Diagnostics.Recorder {
    /// The most events kept waiting (three full batches); past it the oldest go first.
    static let unsentCap = 300
    /// How many gather before `gathered` is called.
    static let gatherSize = 50

    var unsentCount: Int {
        unsent.count
    }

    func keepUnsent(_ event: Platform.Diagnostics.Event, at: Date) {
        guard keepsUnsent else { return }
        unsent.append(Platform.Diagnostics.Stamped(at: at, body: event))
        if unsent.count > Self.unsentCap {
            unsent.removeFirst(unsent.count - Self.unsentCap)
        }
        if unsent.count.isMultiple(of: Self.gatherSize) {
            gathered?()
        }
    }

    /// The oldest waiting events, at most `limit`, with the generation they were recorded in. They are forgotten
    /// here, before anything is sent: whatever happens to the batch, it is never handed out again.
    func takeUnsent(upTo limit: Int) -> (events: [Platform.Diagnostics.Stamped<Platform.Diagnostics.Event>], generation: Int) {
        let batch = Array(unsent.prefix(max(0, limit)))
        unsent.removeFirst(batch.count)
        return (batch, generation)
    }

    /// "help improve retro": off drops what was waiting at once and keeps nothing more; on starts from empty.
    func setKeepsUnsent(_ keeps: Bool) {
        keepsUnsent = keeps
        if !keeps {
            unsent = []
        }
    }

    /// Who to tell when enough events have gathered (`UsageSender`); one listener.
    func whenGathered(_ handler: (@Sendable () -> Void)?) {
        gathered = handler
    }
}
