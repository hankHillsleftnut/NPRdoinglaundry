import Foundation

extension Platform.Diagnostics {
    /// The live "what's going on?" (contract 00 §5c): posts the note to `POST /v2/feedback`, once per press.
    /// It goes straight to the door, not through the outbox: the person is looking at the sheet, the words stay
    /// in it until the server has them, and "try again" sends the same id.
    ///
    /// The note names the page the person was on before the page this is mounted on (`mountedOn`, settings),
    /// read from the pages the recorder saw shown. Nothing else of what the app did goes with it.
    @MainActor
    final class LiveNoteSender: Flows.NoteSending {
        private let backend: any Backend.Sending
        private let recorder: Recorder
        private let reachability: any Backend.Reachability
        private let mountedOn: Screen

        init(backend: any Backend.Sending, recorder: Recorder, reachability: any Backend.Reachability, mountedOn: Screen = .settings) {
            self.backend = backend
            self.recorder = recorder
            self.reachability = reachability
            self.mountedOn = mountedOn
        }

        /// The sender for `platform`, or nil when nobody is signed in (the door needs a token).
        static func make(for platform: Platform.AppEnvironment, mountedOn: Screen = .settings) -> LiveNoteSender? {
            guard case .signedIn? = platform.sessionState else { return nil }
            return LiveNoteSender(backend: platform.client, recorder: platform.diagnostics, reachability: platform.reachability, mountedOn: mountedOn)
        }

        var isOnline: Bool {
            get async { await reachability.isOnline }
        }

        func origin() async -> Screen? {
            await recorder.lastShown(otherThan: mountedOn) ?? mountedOn
        }

        func opened() async {
            await recorder.record(.event(.controlTapped(.feedbackOpen, on: mountedOn)))
            await recorder.record(.event(.sheetOpened(.saySomething)))
        }

        func send(_ note: Flows.Note) async -> Flows.NoteOutcome {
            await recorder.record(.event(.controlTapped(.feedbackSend, on: mountedOn)))
            guard await reachability.isOnline else { return .offline }
            do {
                _ = try await backend.send(Backend.Endpoints.SendFeedback(note))
                return .sent
            } catch let failure as Backend.Failure {
                switch failure.kind {
                case .offline: return .offline
                case .idempotencyMismatch: return .taken
                default: return .failed
                }
            } catch {
                return .failed
            }
        }
    }
}
