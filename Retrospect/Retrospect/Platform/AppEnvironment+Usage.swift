import Foundation

/// The app's side of `POST /v2/events` (contract 00 §5b), kept out of `AppEnvironment.swift`: how the sender is
/// built from the app's own session and client, what happens as the app leaves, and the settings switch.
extension Platform.Diagnostics.UsageSender {
    /// The sender on the app's client. Signed in is what the one session says, asked each time a batch is about to
    /// leave. `sharing` is false in previews and tests (they send nothing); `live` passes what the switch says.
    static func live(
        recorder: Platform.Diagnostics.Recorder,
        client: Backend.Client,
        session: Session.Manager,
        reachability: any Backend.Reachability,
        sharing: Bool
    ) -> Platform.Diagnostics.UsageSender {
        let sender = Platform.Diagnostics.UsageSender(
            recorder: recorder, backend: client, sharing: sharing,
            person: {
                guard case let .signedIn(userID, _) = await session.state else { return nil }
                return userID
            },
            isOnline: { await reachability.isOnline }
        )
        if sharing {
            // Off (previews, tests, a person who said no) never listens; turning the switch on starts it (`setSharing`).
            Task { await sender.start() }
        }
        return sender
    }

    /// The app is going to the background and may not come back: what is waiting goes now. Kept awake on a task of
    /// its own and never awaited by the caller, so a slow door cannot hold up the next diagnostics record.
    /// Nothing is begun while the switch is off.
    @MainActor
    func sendAsTheAppLeaves(keptAwakeBy tasks: Platform.BackgroundTasks) async {
        guard await sharing else { return }
        let awake = tasks.begin("com.shauryanarang.Retrospect.usage.send")
        Task {
            await send(at: .leaving)
            awake.end()
        }
    }
}

extension Platform.AppEnvironment {
    /// "help improve retro" moved (settings › privacy). Off: nothing more is sent, and what was waiting is dropped
    /// at once. The switch itself is stored by its row (`UsagePreference.key`).
    @discardableResult
    func usageSharingChanged(to isOn: Bool) -> Task<Void, Never> {
        Task { [usage] in await usage.setSharing(isOn) }
    }
}
