//
//  InviteList.swift
//  ST.invite: the person's unused invites from `GET /v2/invites/mine`, and the words that go out
//  when one is shared. The code is only ever in the link the door gave and in the share text;
//  nothing here logs, stores or sends it anywhere else.
//
import Foundation
import Observation

/// One invite that can be sent now: it is unused and the door gave a link for it.
struct InviteOffer: Equatable, Identifiable {
    let id: String
    let link: URL

    /// The last part of the link is the code (`/i/<code>`); nil when the link isn't shaped that way.
    var code: String? {
        let last = link.lastPathComponent
        return last.isEmpty || last == "/" ? nil : last
    }

    /// Plain words for a message: the link, then the code and where to type it.
    var shareText: String {
        var lines = ["i'd like you to try retrospect. open this link and you're in:", link.absoluteString]
        if let code {
            lines.append("if the link doesn't open the app, open retrospect and type this code on the invite ticket:")
            lines.append(code)
        }
        lines.append("it works once, so it's yours alone.")
        return lines.joined(separator: "\n")
    }
}

enum InviteListState: Equatable {
    case loading
    case content([InviteOffer])
    /// The door gave this person no invites (waitlisted, or not given any yet).
    case noneYet
    /// Every invite is used or revoked.
    case noneLeft
    /// An unused invite has no link right now, so nothing can be sent.
    case notReady
    case offline
    case failed(String?)

    /// Sorts what the door answered into a state. Used and revoked invites are never offered.
    static func from(_ mine: Session.InvitesMine) -> InviteListState {
        if mine.invites.isEmpty {
            return .noneYet
        }
        let offers = mine.invites
            .filter { $0.state == .unused }
            .compactMap { invite in invite.link.map { InviteOffer(id: invite.id, link: $0) } }
        if !offers.isEmpty {
            return .content(offers)
        }
        let waiting = mine.invites.contains { $0.state == .unused || $0.state == .unknown }
        return waiting ? .notReady : .noneLeft
    }

    static func from(_ error: any Error) -> InviteListState {
        let failure = (error as? Backend.Failure)?.flowFailure
        return failure?.isOffline == true ? .offline : .failed(failure?.message)
    }
}

@MainActor
@Observable
final class InviteListModel {
    private(set) var state: InviteListState = .loading
    @ObservationIgnored private let fetch: @Sendable () async throws -> Session.InvitesMine
    @ObservationIgnored private var generation = 0

    init(fetch: @escaping @Sendable () async throws -> Session.InvitesMine) {
        self.fetch = fetch
    }

    func load() async {
        generation += 1
        let mine = generation
        if case .content = state {} else {
            state = .loading
        }
        do {
            let answer = try await fetch()
            guard mine == generation else { return }
            state = .from(answer)
        } catch is CancellationError {
            return
        } catch {
            guard mine == generation else { return }
            state = .from(error)
        }
    }
}
