//
//  WhatIKnowModel.swift
//  V2.you · YO-5: the page's one state (loading, then what Retro knows) read through `YouData`.
//
import Foundation

@MainActor
@Observable
final class WhatIKnowModel {
    enum State: Equatable, CustomStringConvertible, CustomDebugStringConvertible {
        case loading
        case content(Flows.WhatIKnow)
        case offline(Flows.WhatIKnow?)
        case failed(Flows.Failure)
        var description: String {
            switch self {
            case .loading: "loading"
            case .content: "content"
            case .offline: "offline"
            case .failed: "failed"
            }
        }

        var debugDescription: String {
            description
        }
    }

    private(set) var state: State = .loading
    private let data: any YouData

    init(data: any YouData) {
        self.data = data
    }

    func load() async {
        switch await data.whatIKnow() {
        case .loading: break
        case let .content(known): state = .content(known)
        case let .offline(known): state = .offline(known)
        case let .failed(failure): state = .failed(failure)
        }
    }

    /// "2 answers changed" / "1 answer changed"; nil hides the row.
    static func changedLine(_ count: Int?) -> String? {
        guard let count, count > 0 else { return nil }
        return count == 1 ? "1 answer changed" : "\(count) answers changed"
    }
}
