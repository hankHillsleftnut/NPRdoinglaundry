import Observation
@testable import Retrospect
import Testing

@MainActor
struct SourcesPageLiveTests {
    @Observable
    final class Data: Flows.SourcesData {
        var sources = SampleSettings.paperSources
        var capabilities = Flows.SourcesCapabilities(canSync: false, canDisconnect: false, canDeleteData: false)
        var lastFailure: Flows.ConnectFailure?
        func refresh() async {}
        func connect(_ id: String) async {}
        func sync(_ id: String) async {}
        func disconnect(_ id: String) async {}
        func deleteData(of id: String) async {}
    }

    @Test func liveHidesMissingDoorsAndSampleKeepsThem() {
        let data = Data()
        let page = SourcePage(data: data, id: "calendar", back: {})
        #expect(!page.showsSync && !page.showsDisconnect && !page.showsDeleteData)
        let sample = SourcePage(data: SampleSettings(), id: "calendar", back: {})
        #expect(sample.showsSync && sample.showsDisconnect && sample.showsDeleteData)
        data.capabilities = .init(canSync: true, canDisconnect: false, canDeleteData: true)
        #expect(page.showsSync && !page.showsDisconnect && page.showsDeleteData)
        let disconnected = SourcePage(data: data, id: "voice-notes", back: {})
        #expect(!disconnected.showsSync && !disconnected.showsDisconnect && !disconnected.showsDeleteData)
    }

    @Test func hubOpensSourcesAboveAccount() {
        var path: [SettingsRoute] = []
        let hub = SettingsHubV0Page(open: { path.append($0) }, back: {})
        #expect(SettingsHubV0Page.rows == [.dailyBrief, .sources, .account])
        hub.open(.sources)
        #expect(path == [.sources])
    }

    @Test func narrowRoutingOnlyOpensPagesWithDetails() {
        let data = Data()
        #expect(SettingsDestinations.sourcesView(for: .sources, data: data, open: { _ in }, back: {}) != nil)
        #expect(SettingsDestinations.sourcesView(for: .source("calendar"), data: data, open: { _ in }, back: {}) != nil)
        #expect(SettingsDestinations.sourcesView(for: .source("voice-notes"), data: data, open: { _ in }, back: {}) == nil)
        #expect(SourcesPage.rowIdentifier("calendar") == "sources.row.calendar")
    }

    @Test func contextUsesLiveSourcesAndDefaultsToTheSample() {
        let sample = SampleSettings()
        let live = Data()
        live.sources = []
        let context = SettingsDestinations.Context(data: sample, open: { _ in }, back: {}, sources: live)
        #expect(context.sources === live)
        #expect(SettingsDestinations.view(for: .source("calendar"), in: context) == nil)
        let launcher = SettingsDestinations.Context(data: sample, open: { _ in }, back: {})
        #expect(launcher.sources === sample)
        #expect(SettingsDestinations.view(for: .source("calendar"), in: launcher) != nil)
        let sourcesOnly = SettingsDestinations.Context(sources: live, open: { _ in }, back: {})
        #expect(SettingsDestinations.view(for: .sources, in: sourcesOnly) != nil)
        #expect(SettingsDestinations.view(for: .dailyBrief, in: sourcesOnly) == nil)
    }

    @Test func expiredRowsOfferReconnectEvenWithoutADetailPage() throws {
        let data = Data()
        let expired = try #require(data.sources.first { $0.status == .needsYou })
        #expect(SourcesPage.showsReconnect(expired))
        #expect(SourcePage(data: data, id: expired.id, back: {}).showsReconnect)
        var unsupported = expired
        unsupported.canConnect = false
        #expect(!SourcesPage.showsReconnect(unsupported))
        data.sources = [unsupported]
        #expect(!SourcePage(data: data, id: expired.id, back: {}).showsReconnect)
    }

    @Test func failuresReachBothPagesAndTheSampleStaysQuiet() {
        let data = Data()
        let list = SourcesPage(data: data, open: { _ in }, back: {})
        let detail = SourcePage(data: data, id: "calendar", back: {})
        data.lastFailure = .offline
        #expect(list.notice == "you're offline. try again when you're back online.")
        #expect(detail.notice == list.notice)
        data.lastFailure = .couldNotConnect
        #expect(list.notice == "couldn't connect. try again.")
        #expect(detail.notice == list.notice)
        #expect(SampleSettings().notice == nil)
    }

    @Test func hubRowsNameTheirRoutesIncludingTheBrief() {
        #expect(SettingsHubV0Page.row(for: .dailyBrief)?.title == "daily brief")
        #expect(SettingsHubV0Page.row(for: .dailyBrief)?.symbol == "sun.horizon")
        #expect(SettingsHubV0Page.row(for: .dailyBrief)?.identifier == "settings.row.dailyBrief")
        #expect(SettingsHubV0Page.row(for: .sources)?.title == "sources")
        #expect(SettingsHubV0Page.row(for: .account)?.identifier == "settings.row.account")
        #expect(SettingsHubV0Page.row(for: .source("calendar")) == nil)
    }
}
