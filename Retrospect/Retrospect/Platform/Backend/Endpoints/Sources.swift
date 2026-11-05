import Foundation

extension Backend.Endpoints {
    /// `GET /v2/sources` (contract 06 §4): the places Retro can learn from and where each stands. The server owns every
    /// name and purpose line; the app draws them.
    struct GetSources: Backend.Endpoint {
        struct Listed: Decodable, Sendable, Equatable {
            let sources: [Backend.Sources.Source]
        }

        typealias Response = Listed

        init() {}

        var method: Backend.Method {
            .get
        }

        var path: Backend.PathTemplate {
            .sources
        }
    }

    /// `POST /v2/sources/:id/connect` (contract 06 §4): start connecting an account source. An empty body; the answer is
    /// a browser sign-in address. Every call makes a fresh sign-in on the server, so the key is a fresh UUID.
    struct ConnectSourceStart: Backend.Endpoint {
        typealias Response = Backend.Sources.Started

        let id: String
        let key: UUID

        init(id: String, key: UUID = UUID()) {
            self.id = id
            self.key = key
        }

        var method: Backend.Method {
            .post
        }

        var path: Backend.PathTemplate {
            .sourceConnect
        }

        var pathParameters: [String: String] {
            ["id": id]
        }

        var idempotencyKey: UUID? {
            key
        }
    }

    /// `GET /v2/knows-you` (contract 01 §5): how well Retro knows the person.
    struct GetKnowsYou: Backend.Endpoint {
        typealias Response = Backend.Sources.KnowsYouRead

        init() {}

        var method: Backend.Method {
            .get
        }

        var path: Backend.PathTemplate {
            .knowsYou
        }
    }
}

extension Backend {
    /// Contract 06 §4's `Source` and the connect answer. Every enum is a closed list that decodes an unknown word as
    /// `unknown` (contract rule 5), so a new status or place never fails the list.
    enum Sources {
        enum Place: String, Flows.ContractEnum {
            case onPhone, account, file, unknown
        }

        enum Status: String, Flows.ContractEnum {
            case connected, syncing, needsYou, notConnected, comingSoon, unknown
        }

        /// One source as the server lists it.
        struct Source: Decodable, Sendable, Equatable {
            let id: String
            let name: String
            let place: Place
            let status: Status
            let purpose: String
            let problem: String?
            let reads: String?
            let helpsMeSee: String?
            let lastReadAt: Date?
            let hasData: Bool
            let sharedGrant: String?

            private enum CodingKeys: String, CodingKey {
                case id, name, status, purpose, problem, reads, helpsMeSee, lastReadAt, hasData, sharedGrant
                case place = "where"
            }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                id = try container.decode(String.self, forKey: .id)
                name = try container.decode(String.self, forKey: .name)
                place = try container.decodeIfPresent(Place.self, forKey: .place) ?? .unknown
                status = try container.decodeIfPresent(Status.self, forKey: .status) ?? .unknown
                purpose = try container.decodeIfPresent(String.self, forKey: .purpose) ?? ""
                problem = try container.decodeIfPresent(String.self, forKey: .problem)
                reads = try container.decodeIfPresent(String.self, forKey: .reads)
                helpsMeSee = try container.decodeIfPresent(String.self, forKey: .helpsMeSee)
                lastReadAt = try? container.decodeIfPresent(Date.self, forKey: .lastReadAt)
                hasData = try container.decodeIfPresent(Bool.self, forKey: .hasData) ?? false
                sharedGrant = try container.decodeIfPresent(String.self, forKey: .sharedGrant)
            }

            init(
                id: String, name: String, place: Place, status: Status, purpose: String = "", problem: String? = nil,
                reads: String? = nil, helpsMeSee: String? = nil, lastReadAt: Date? = nil, hasData: Bool = false, sharedGrant: String? = nil
            ) {
                self.id = id
                self.name = name
                self.place = place
                self.status = status
                self.purpose = purpose
                self.problem = problem
                self.reads = reads
                self.helpsMeSee = helpsMeSee
                self.lastReadAt = lastReadAt
                self.hasData = hasData
                self.sharedGrant = sharedGrant
            }
        }

        /// How a connect starts: in a browser sheet, on the phone, or a way this build does not know.
        enum Mode: String, Flows.ContractEnum {
            case browser, onPhone, unknown
        }

        /// `POST /v2/sources/:id/connect`'s answer. The address is kept only when it reads as a URL.
        struct Started: Decodable, Sendable, Equatable {
            let mode: Mode
            let authorizationUrl: URL?

            private enum CodingKeys: String, CodingKey {
                case mode, authorizationUrl
            }

            init(mode: Mode, authorizationUrl: URL?) {
                self.mode = mode
                self.authorizationUrl = authorizationUrl
            }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                mode = try container.decodeIfPresent(Mode.self, forKey: .mode) ?? .unknown
                authorizationUrl = (try? container.decodeIfPresent(String.self, forKey: .authorizationUrl)).flatMap { URL(string: $0) }
            }
        }

        /// `GET /v2/knows-you`'s answer.
        struct KnowsYouRead: Decodable, Sendable, Equatable {
            let level: Flows.KnowsYou.Level
            let connectedSources: Int
            let answers: Int

            init(level: Flows.KnowsYou.Level, connectedSources: Int, answers: Int) {
                self.level = level
                self.connectedSources = connectedSources
                self.answers = answers
            }
        }
    }
}
