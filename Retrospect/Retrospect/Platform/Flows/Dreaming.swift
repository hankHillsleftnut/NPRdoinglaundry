//
//  Dreaming.swift
//  Change 48 (F243 E1, F260 "live from their sources"): the seam getting ready reads its thinking-aloud lines
//  from. Every line comes from the first real read of the person's connected calendar and mail, checked on the
//  brain (no one else's name, nothing private, nothing the read doesn't say). The seam never makes a line up:
//  with nothing connected, or nothing safe to say yet, it has no lines. The lines are the person's: nothing here
//  logs them, and `description` names only counts.
//
import Foundation
import Observation

extension Flows {
    /// One thinking-aloud line, as shown.
    struct DreamLine: Identifiable, Hashable, Sendable {
        let id: String
        let text: String
    }

    /// Where the first read is, as the page sees it.
    struct DreamingState: Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
        /// Every line so far, oldest first; a line keeps its place once shown.
        var lines: [DreamLine] = []
        /// Something has arrived from a connected calendar or mailbox.
        var hasSources = false
        /// The read is still going.
        var reading = false
        /// The page has asked at least once and had an answer.
        var hasAnswered = false

        var description: String {
            "lines=\(lines.count) sources=\(hasSources) reading=\(reading)"
        }

        var debugDescription: String {
            description
        }
    }

    /// The lines getting ready shows while the first episode is made.
    @MainActor
    protocol Dreaming: AnyObject, Observable {
        var state: DreamingState { get }
        /// Asks once for new lines. The page calls it with its episode watch; the seam never polls by itself.
        func refresh() async
    }
}

/// No lines, ever: the page shows the dot and the field only (previews, the sample flow, a stack without a server).
@MainActor
@Observable
final class NoDreaming: Flows.Dreaming {
    private(set) var state = Flows.DreamingState()
    func refresh() async {}
}

/// The live seam: `GET /v2/onboarding/dreaming`. Lines only grow, in the order the server gives them; a failed
/// ask keeps what was there. After `stop()` it asks nothing and shows nothing new.
@MainActor
@Observable
final class LiveDreaming: Flows.Dreaming {
    private(set) var state = Flows.DreamingState()

    @ObservationIgnored private let fetch: () async -> Backend.Endpoints.OnboardingDreaming.Dreaming?
    @ObservationIgnored private var stopped = false

    init(fetch: @escaping () async -> Backend.Endpoints.OnboardingDreaming.Dreaming?) {
        self.fetch = fetch
    }

    convenience init(client: any Backend.Sending) {
        self.init(fetch: { try? await client.send(Backend.Endpoints.OnboardingDreaming()) })
    }

    func stop() {
        stopped = true
    }

    func refresh() async {
        guard !stopped, let answer = await fetch(), !stopped else { return }
        state = Self.merged(state, with: answer)
    }

    /// Pure: the new answer onto what is shown. Shown lines keep their place; new ones join at the end; a line the
    /// server no longer sends stays (a restarted brain answers empty for a while).
    static func merged(_ state: Flows.DreamingState, with answer: Backend.Endpoints.OnboardingDreaming.Dreaming) -> Flows.DreamingState {
        var next = state
        var known = Set(state.lines.map(\.id))
        for line in answer.lines where !known.contains(line.id) {
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            known.insert(line.id)
            next.lines.append(Flows.DreamLine(id: line.id, text: text))
        }
        next.hasSources = state.hasSources || !answer.sources.isEmpty
        next.reading = answer.reading
        next.hasAnswered = true
        return next
    }
}
