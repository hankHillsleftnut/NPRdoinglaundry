import Foundation
@testable import Retrospect
import Testing

/// CN.google: the three source doors' shapes and their answers against contract 06 §4 and contract 01 §5's fixtures.
struct SourcesEndpointTests {
    private func read<Payload: Decodable>(_: Payload.Type, _ folder: String, _ name: String) throws -> Payload {
        try JSONDecoder.contract.decode(Backend.Envelope<Payload>.self, from: Fixtures.data(folder, name)).data
    }

    @Test("the sources door is an authenticated GET, the connect door a keyed POST with no body, knows-you a GET")
    func theDoorsHaveTheirShapes() {
        let list = Backend.Endpoints.GetSources()
        #expect(list.method == .get && list.path == .sources && list.path.rawValue == "/v2/sources")
        #expect(list.requiresAuth && list.idempotencyKey == nil && list.body == nil)

        let key = UUID()
        let connect = Backend.Endpoints.ConnectSourceStart(id: "google_calendar", key: key)
        #expect(connect.method == .post && connect.path == .sourceConnect && connect.path.rawValue == "/v2/sources/:id/connect")
        #expect(connect.pathParameters == ["id": "google_calendar"])
        #expect(connect.idempotencyKey == key && connect.body == nil && connect.requiresAuth)
        #expect(Backend.Endpoints.ConnectSourceStart(id: "x").idempotencyKey != Backend.Endpoints.ConnectSourceStart(id: "x").idempotencyKey)

        let knows = Backend.Endpoints.GetKnowsYou()
        #expect(knows.method == .get && knows.path == .knowsYou && knows.path.rawValue == "/v2/knows-you")
        #expect(knows.requiresAuth && knows.idempotencyKey == nil)
    }

    @Test("fixtures 06/sources and 06/sources.minimal decode")
    func theListDecodes() throws {
        let full = try read(Backend.Endpoints.GetSources.Listed.self, "06", "sources")
        #expect(full.sources.count == 19)
        let calendar = try #require(full.sources.first { $0.id == "google_calendar" })
        #expect(calendar.place == .account && calendar.status == .connected && calendar.hasData && calendar.lastReadAt != nil)
        let health = try #require(full.sources.first { $0.id == "healthkit" })
        #expect(health.place == .onPhone && health.status == .syncing)

        let minimal = try read(Backend.Endpoints.GetSources.Listed.self, "06", "sources.minimal")
        #expect(minimal.sources.count == 1)
        #expect(minimal.sources[0].status == .notConnected && minimal.sources[0].lastReadAt == nil && minimal.sources[0].problem == nil)
    }

    @Test("an unknown status word and an unknown place word decode as unknown, never failing the list")
    func unknownWordsAreKept() throws {
        func row(_ id: String, _ place: String, _ status: String, at: String = "null") -> String {
            #"{"id":"\#(id)","name":"\#(id)","where":"\#(place)","status":"\#(status)","purpose":"p","problem":null,"#
                + #""reads":null,"helpsMeSee":null,"lastReadAt":\#(at),"hasData":false,"sharedGrant":null}"#
        }
        let rows = [row("a", "onWatch", "syncing"), row("b", "account", "paused"), row("c", "account", "notConnected", at: "\"not a date\"")]
        let json = #"{"success":true,"data":{"sources":["# + rows.joined(separator: ",") + "]}}"
        let listed = try JSONDecoder.contract.decode(Backend.Envelope<Backend.Endpoints.GetSources.Listed>.self, from: Data(json.utf8)).data
        #expect(listed.sources.map(\.place) == [.unknown, .account, .account])
        #expect(listed.sources.map(\.status) == [.syncing, .unknown, .notConnected])
        #expect(listed.sources[2].lastReadAt == nil)
    }

    @Test("the connect answer: the browser fixture reads, an unknown mode or a bad address is kept as unknown or nil")
    func theConnectAnswerDecodes() throws {
        let started = try read(Backend.Sources.Started.self, "06", "source.connect.response")
        #expect(started.mode == .browser && started.authorizationUrl?.host() == "accounts.google.com")
        let browser = try read(Backend.Sources.Started.self, "06", "source.connect.browser")
        #expect(browser.mode == .browser && browser.authorizationUrl != nil)
        let odd = try JSONDecoder.contract.decode(Backend.Sources.Started.self, from: Data(#"{"mode":"carrier-pigeon","authorizationUrl":42}"#.utf8))
        #expect(odd.mode == .unknown && odd.authorizationUrl == nil)
    }

    @Test("the three knows-you fixtures decode, and the meter fills 1, 3, 5 plus one for a connected source")
    @MainActor func theMeterIsPinned() throws {
        let little = try read(Backend.Sources.KnowsYouRead.self, "01", "knows-you.little")
        let better = try read(Backend.Sources.KnowsYouRead.self, "01", "knows-you.better")
        let well = try read(Backend.Sources.KnowsYouRead.self, "01", "knows-you.well")
        #expect([little.level, better.level, well.level] == [.little, .better, .well])
        for read in [little, better, well] {
            let meter = LiveConnectData.knowsYou(from: read)
            let base = [Flows.KnowsYou.Level.little: 1, .better: 3, .well: 5][read.level] ?? 1
            #expect(meter.steps == 6 && meter.level == read.level)
            #expect(meter.filled == min(base + (read.connectedSources >= 1 ? 1 : 0), 6))
        }
        func filled(_ level: Flows.KnowsYou.Level, _ connected: Int) -> Int {
            LiveConnectData.knowsYou(from: .init(level: level, connectedSources: connected, answers: 0)).filled
        }
        #expect(filled(.little, 0) == 1 && filled(.little, 1) == 2 && filled(.better, 0) == 3 && filled(.better, 2) == 4)
        #expect(filled(.well, 0) == 5 && filled(.well, 3) == 6 && filled(.unknown, 0) == 1)
    }
}
