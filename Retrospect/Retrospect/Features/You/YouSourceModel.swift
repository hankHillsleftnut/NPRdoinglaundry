//
//  YouSourceModel.swift
//  V2.you · YO-3: one state (loading, the entry, or gone), loaded once. Your words are not editable from
//  You (founder 27 Oct: editable in Journal only), so this page only reads.
//
import Foundation

@MainActor
@Observable
final class YouSourceModel {
    enum State: Equatable, CustomStringConvertible, CustomDebugStringConvertible {
        case loading
        case content(Flows.SourceEntry)
        /// The source doesn't exist (any more).
        case gone
        case offline(Flows.SourceEntry?)
        case failed(Flows.Failure)
        var description: String {
            switch self {
            case .loading: "loading"
            case .content: "content"
            case .gone: "gone"
            case .offline: "offline"
            case .failed: "failed"
            }
        }

        var debugDescription: String {
            description
        }
    }

    private(set) var state: State = .loading
    let sourceID: String
    let sourceKind: String
    private let data: any YouData

    init(sourceID: String, data: any YouData) {
        // Preserve YouStack's existing String route: live sources carry "kind:id"; older entry routes carry just the UUID.
        let parts = sourceID.split(separator: ":", maxSplits: 1).map(String.init)
        self.sourceID = parts.count == 2 ? parts[1] : sourceID
        sourceKind = parts.count == 2 ? parts[0] : "entry"
        self.data = data
    }

    /// Loads once: coming back to the page (after YO-5) keeps what is shown.
    func load() async {
        if case .content = state {
            return
        }
        switch await data.source(kind: sourceKind, id: sourceID) {
        case .loading: break
        case let .content(entry): state = .content(entry)
        case let .offline(entry): state = .offline(entry)
        case let .failed(failure): state = .failed(failure)
        }
    }

    var entry: Flows.SourceEntry? {
        switch state {
        case let .content(entry): entry
        case let .offline(entry): entry
        case .loading, .gone, .failed: nil
        }
    }
}
