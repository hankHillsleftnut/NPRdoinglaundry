import Foundation
@testable import Retrospect
import Testing

/// F256: YO-1 lays out at its final size from the first frame, says nothing about loading under a
/// drawn map, and labels its orbs from the areas Retro holds.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct YouRestLayoutTests {
    /// A seam that already holds the tab's rest and areas (the live seam after its first read).
    final class HeldYou: YouData {
        var heldAtRest: Flows.YouAtRest? = SampleYou.liveAtRest
        var heldWhatIKnow: Flows.WhatIKnow? = SampleYou.liveWhatIKnow
        func atRest() async -> Flows.YouState<Flows.YouAtRest> { .content(SampleYou.liveAtRest) }
        func ask(_: String) async -> Result<Flows.Answer, Flows.Failure> { .failure(.server) }
        func whatIKnow() async -> Flows.YouState<Flows.WhatIKnow> { .content(SampleYou.liveWhatIKnow) }
        func source(kind _: String, id _: String) async -> Flows.YouState<Flows.SourceEntry> { .failed(.gone) }
        func node(_: Flows.NodeRef) async -> Flows.YouState<Flows.Node> { .failed(.gone) }
        func answer(_: Flows.NodeAnswer, node _: String) async {}
    }

    @Test("the two rows stand before the data does, so nothing grows under the map")
    func rowsReserveTheirPlace() {
        let before = YouPage.restRows(for: nil)
        let after = YouPage.restRows(for: SampleYou.liveAtRest)
        #expect(before == [.whatIKnow, .sources(nil)])
        #expect(after == [.whatIKnow, .sources("4 connected · 4 need you")])
        #expect(before.count == after.count)
    }

    @Test("a page built again starts from what the seam holds: no loading frame")
    func heldRestOnTheFirstFrame() {
        let model = YouModel(data: HeldYou())
        #expect(model.restState == .content(SampleYou.liveAtRest))
        #expect(model.mapLabels == ["your days", "your people", "how you work", "what you want"])
    }

    @Test("nothing held: loading, then the rows and labels arrive in place")
    func loadsInPlace() async {
        let held = HeldYou()
        held.heldAtRest = nil
        held.heldWhatIKnow = nil
        let model = YouModel(data: held)
        #expect(model.restState == .loading)
        #expect(model.mapLabels.isEmpty)
        await model.load()
        #expect(model.restState == .content(SampleYou.liveAtRest))
        #expect(model.mapLabels.count == YouModel.mapOrbs)
    }

    @Test("labels: most answers first, empty areas and 'other' left out, four at most")
    func labelsRankAreas() {
        let unknown = Flows.KnownArea(id: "unknown", title: "other", answers: SampleYou.whatIKnow.areas[0].answers, quietLine: nil)
        let known = Flows.WhatIKnow(changedThisWeek: nil, areas: SampleYou.liveWhatIKnow.areas + [unknown])
        #expect(YouModel.mapLabels(known) == ["your days", "your people", "how you work", "what you want"])
        #expect(YouModel.mapLabels(.init(changedThisWeek: nil, areas: [])).isEmpty)
    }

    @Test("the sample's named orbs keep Paper's names: no area labels over them")
    func sampleKeepsPaperNames() async {
        let model = YouModel(data: HeldYou(), nodeRefs: ["maya": SampleYou.priya.ref])
        await model.load()
        #expect(model.mapLabels.isEmpty)
    }
}
