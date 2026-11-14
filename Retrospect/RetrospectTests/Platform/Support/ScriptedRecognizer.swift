import Foundation
@testable import Retrospect

@MainActor
final class ScriptedRecognizer: Platform.Speech.Recognizing {
    var availability = Platform.Speech.Availability.available
    var access = Platform.Speech.Access.allowed
    var level = 0.0
    var isDenied = false
    private(set) var requests = 0
    private(set) var starts = 0
    private(set) var stops = 0
    private(set) var finishes = 0
    private var continuation: AsyncStream<Platform.Speech.Transcript>.Continuation?

    func requestAccess() async -> Platform.Speech.Access {
        requests += 1
        return access
    }

    func transcribe() -> AsyncStream<Platform.Speech.Transcript> {
        starts += 1
        let (stream, continuation) = AsyncStream.makeStream(of: Platform.Speech.Transcript.self)
        self.continuation = continuation
        return stream
    }

    func say(_ event: Platform.Speech.Transcript) { continuation?.yield(event) }

    func finish() { finishes += 1 }

    func stop() {
        stops += 1
        continuation?.finish()
        continuation = nil
    }
}
