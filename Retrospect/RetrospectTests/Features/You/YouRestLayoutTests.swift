import Foundation
@testable import Retrospect
import SwiftUI
import Testing
import UIKit

/// F256: YO-1 lays out at its final size from the first frame, says nothing about loading under a
/// drawn map, and labels its orbs from the areas Retro holds.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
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
        func answer(_: Flows.NodeAnswer, node _: String) async -> Bool { false }
    }

    @Test("the two rows stand before the data does, so nothing grows under the map")
    func rowsReserveTheirPlace() {
        let before = YouPage.restRows(for: nil)
        let after = YouPage.restRows(for: SampleYou.liveAtRest)
        #expect(before == [.whatIKnow, .sources(nil)])
        #expect(after == [.whatIKnow, .sources("4 connected · 4 need you")])
        #expect(before.count == after.count)
    }

    @Test("#399: only a read on its way leaves the sources line pending; a failed first read says so in the row")
    func failedReadIsNotPending() {
        #expect(YouPage.restRows(in: .loading) == [.whatIKnow, .sources(nil)])
        #expect(YouPage.restRows(in: .failed(.server)) == [.whatIKnow, .sources("couldn't load this")])
        #expect(YouPage.restRows(in: .offline(nil)) == [.whatIKnow, .sources("you're offline")])
        // what was held stays, offline or not
        let held = [YouPage.RestRow.whatIKnow, .sources("4 connected · 4 need you")]
        #expect(YouPage.restRows(in: .offline(SampleYou.liveAtRest)) == held)
        #expect(YouPage.restRows(in: .content(SampleYou.liveAtRest)) == held)
        // the placeholder's words are never a real line
        for state in [Flows.YouState<Flows.YouAtRest>.failed(.server), .offline(nil)] {
            #expect(!YouPage.restRows(in: state).contains(.sources(YouPage.sourcesPlaceholder)))
        }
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

    private static let screen = CGSize(width: 402, height: 874)

    @MainActor
    private final class MapFrames {
        var map: CGRect?
        var labels: [String: CGRect] = [:]
    }

    @Test("the complete live category labels fit the map window at every text size", arguments: [UIUserInterfaceStyle.light, .dark])
    func categoryLabelsFit(style: UIUserInterfaceStyle) async throws {
        let labels = YouModel.mapLabels(SampleYou.liveWhatIKnow)
        for size in DynamicTypeSize.allCases {
            let frames = MapFrames()
            let map = YouMap(labels: false, areaLabels: labels)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.map = $0 }
                .environment(\.youMapLabelFrame) { frames.labels[$0] = $1 }
                .environment(\.dynamicTypeSize, size)
                .frame(width: Self.screen.width - 2 * RDimension.spaceScreenMargin)
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(origin: .zero, size: Self.screen)
            window.overrideUserInterfaceStyle = style
            window.rootViewController = UIHostingController(rootView: map)
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            for _ in 0 ..< 100 where frames.labels.count != labels.count || frames.map == nil {
                try await Task.sleep(for: .milliseconds(10))
            }
            let frame = try #require(frames.map)
            let scale: CGFloat = size.isAccessibilitySize ? 0.6 : 1
            let drawing = CGRect(
                x: frame.midX - YouMap.window.width * scale / 2, y: frame.minY,
                width: YouMap.window.width * scale, height: YouMap.window.height * scale
            )
            #expect(frames.labels.count == labels.count)
            for label in labels {
                let wholeLabel = try #require(frames.labels[label])
                #expect(wholeLabel.width > 0 && wholeLabel.height > 0)
                #expect(drawing.insetBy(dx: -0.5, dy: -0.5).contains(wholeLabel), "\(size): complete label \(label) \(wholeLabel) must fit \(drawing)")
            }
        }
    }

    @Test("the production sources row keeps its height when its pending line resolves", arguments: [UIUserInterfaceStyle.light, .dark])
    func sourcesRowKeepsItsHeight(style: UIUserInterfaceStyle) throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let width = Self.screen.width - 2 * RDimension.spaceScreenMargin
        let resolved = [
            "2 connected", "4 connected · 4 need you", "0 connected · 1 needs you",
            YouPage.sourcesLine([]), YouPage.sourcesOffline, YouPage.sourcesFailed,
        ]
        for size in DynamicTypeSize.allCases {
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(origin: .zero, size: Self.screen)
            window.overrideUserInterfaceStyle = style
            defer { window.isHidden = true }
            let proposal = CGSize(width: width, height: Self.screen.height)
            var pending: CGSize?
            for line in [nil] + resolved.map(Optional.some) {
                // Each state gets a fresh host, so a deferred rootView update cannot compare stale content.
                let controller = UIHostingController(rootView: YouPage.sourcesRow(line).environment(\.dynamicTypeSize, size))
                window.rootViewController = controller
                window.makeKeyAndVisible()
                let measured = controller.sizeThatFits(in: proposal)
                if let pending {
                    #expect(
                        abs(measured.height - pending.height) < 0.5,
                        "\(size): \(line ?? "pending") changes the pending row from \(pending.height) to \(measured.height)"
                    )
                } else {
                    pending = measured
                }
            }
        }
    }
}
