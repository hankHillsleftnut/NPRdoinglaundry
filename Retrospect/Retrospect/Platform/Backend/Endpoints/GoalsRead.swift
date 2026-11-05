import Foundation

extension Backend {
    enum Goals {
        struct ReadOut: Decodable, Sendable, Equatable {
            let read: Read?
        }

        struct Read: Decodable, Sendable, Equatable {
            let asOf: Date
            let lines: [Line]
        }

        struct Line: Decodable, Sendable, Equatable {
            let key: String
            let text: String
            let guess: Bool
            let basedOn: [Evidence]
        }

        struct Evidence: Decodable, Sendable, Equatable {
            /// Kept verbatim, including kinds a newer door introduces.
            let kind: String
            let at: Date
            let text: String
        }
    }
}

extension Backend.Endpoints {
    struct GoalsRead: Backend.Endpoint {
        typealias Response = Backend.Goals.ReadOut

        var method: Backend.Method {
            .get
        }

        var path: Backend.PathTemplate {
            .goalsRead
        }
    }
}
