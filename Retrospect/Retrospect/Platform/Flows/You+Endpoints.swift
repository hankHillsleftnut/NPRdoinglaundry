//
//  You+Endpoints.swift
//  The You tab's brain doors (V2.you): the request types the live data source sends. Moved out of
//  You.swift unchanged (file length).
//
import Foundation

extension Backend.Endpoints {
    struct Portrait: Backend.Endpoint {
        struct Found: Decodable, Sendable, Equatable {
            let portrait: Backend.You.Portrait
        }

        typealias Response = Found
        var method: Backend.Method {
            .get
        }

        var path: Backend.PathTemplate {
            .youPortrait
        }
    }

    struct Understanding: Backend.Endpoint {
        struct Found: Decodable, Sendable, Equatable {
            let understanding: Backend.You.Understanding
        }

        typealias Response = Found
        var method: Backend.Method {
            .get
        }

        var path: Backend.PathTemplate {
            .youUnderstanding
        }
    }

    struct NodeByID: Backend.Endpoint {
        struct Found: Decodable, Sendable, Equatable {
            let node: Backend.You.Node
        }

        typealias Response = Found
        let kind: String
        let id: String
        var pathParameters: [String: String] {
            ["kind": kind, "id": id]
        }

        var method: Backend.Method {
            .get
        }

        var path: Backend.PathTemplate {
            .youNodeByKindByID
        }
    }

    struct SourceByID: Backend.Endpoint {
        struct Found: Decodable, Sendable, Equatable {
            let source: Backend.You.Source
        }

        typealias Response = Found
        let kind: String
        let id: String
        var pathParameters: [String: String] {
            ["kind": kind, "id": id]
        }

        var method: Backend.Method {
            .get
        }

        var path: Backend.PathTemplate {
            .youSourceByKindByID
        }
    }

    struct SourcesList: Backend.Endpoint {
        struct Found: Decodable, Sendable, Equatable {
            let sources: [Backend.You.ListedSource]
        }

        typealias Response = Found
        var method: Backend.Method {
            .get
        }

        var path: Backend.PathTemplate {
            .sources
        }
    }

    struct SearchYou: Backend.Endpoint {
        struct Found: Decodable, Sendable, Equatable {
            let search: Backend.You.Search
        }

        typealias Response = Found
        let body: Backend.You.Search.Body?
        let key: UUID
        init(body: Backend.You.Search.Body, key: UUID) {
            precondition(key == body.clientSearchId)
            self.body = body
            self.key = key
        }

        var method: Backend.Method {
            .post
        }

        var path: Backend.PathTemplate {
            .youSearch
        }

        var idempotencyKey: UUID? {
            key
        }

        var timeout: Duration {
            .seconds(30)
        }

        var retry: Backend.RetryPolicy {
            .never
        }
    }

    /// Y.live-steps: what the search has found so far. No LLM call; one embedding and hybrid search: short, one try, no key.
    struct SearchSourcesYou: Backend.Endpoint {
        struct Found: Decodable, Sendable, Equatable {
            let found: Backend.You.Found
        }

        typealias Response = Found
        let body: Backend.You.Search.Body?
        init(body: Backend.You.Search.Body) {
            self.body = body
        }

        var method: Backend.Method {
            .post
        }

        var path: Backend.PathTemplate {
            .youSearchSources
        }

        var timeout: Duration {
            .seconds(8)
        }

        var retry: Backend.RetryPolicy {
            .never
        }
    }

    struct ClaimVerdict: Backend.Endpoint {
        typealias Response = Backend.You.Verdict
        let kind: String
        let id: String
        let body: Backend.You.Verdict.Body?
        let key: UUID
        init(kind: String, id: String, body: Backend.You.Verdict.Body, key: UUID) {
            self.kind = kind
            self.id = id
            self.body = body
            self.key = key
        }

        var method: Backend.Method {
            .post
        }

        var path: Backend.PathTemplate {
            .youClaimVerdict
        }

        var pathParameters: [String: String] {
            ["kind": kind, "id": id]
        }

        var idempotencyKey: UUID? {
            key
        }

        var retry: Backend.RetryPolicy {
            .never
        }
    }
}
