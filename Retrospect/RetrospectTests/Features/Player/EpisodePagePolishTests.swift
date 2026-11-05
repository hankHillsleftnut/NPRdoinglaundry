@testable import Retrospect
import SwiftUI
import Testing

@MainActor
struct EpisodePagePolishTests {
    @Test("reserved word widths wrap at the same positions for every playback highlight")
    func stableTranscriptWrapping() {
        let _: any SwiftUI.Layout = TranscriptWordsLayout(lineHeight: 32)
        // The word boxes reserve max(regular, bold), independent of which line is current.
        let reserved: [CGSize] = [
            CGSize(width: 110, height: 29), CGSize(width: 130, height: 29),
            CGSize(width: 120, height: 29), CGSize(width: 220, height: 29),
        ]
        let frames = TranscriptWordsLayout.frames(width: 346, sizes: reserved, lineHeight: 32)
        #expect(frames.map(\.minY) == [0, 0, 32, 32])
        #expect(frames.map(\.minX) == [0, 110, 0, 120])
        #expect(frames.allSatisfy { $0.maxX <= 346 })
        #expect(frames.last?.maxY == 61)
    }

    @Test("a wrapped long word reserves its full height before the next row")
    func longTranscriptWord() {
        let frames = TranscriptWordsLayout.frames(
            width: 346, sizes: [CGSize(width: 346, height: 90), CGSize(width: 100, height: 29)], lineHeight: 32
        )
        #expect(frames[1].minY == 90)
        #expect(TranscriptWordsLayout.frames(width: 346, sizes: [], lineHeight: 32).isEmpty)
    }

    @Test("the line being read never receives an edge mask at any scroll position")
    func currentLineIsOpaque() {
        for edges in [TranscriptEdges(), TranscriptEdges(reduceTransparency: true), TranscriptEdges(accessibilitySize: true)] {
            for y in stride(from: -100, through: 900, by: 10) {
                #expect(edges.stops(line: CGRect(x: 0, y: CGFloat(y), width: 346, height: 87), viewport: 700, isCurrent: true).isEmpty)
            }
        }
    }

    @Test("words fade linearly to the surface at both edges, without a blurred copy")
    func plainFade() throws {
        let edges = TranscriptEdges()
        for y in [0.0, 652.0] {
            let line = CGRect(x: 0, y: y, width: 346, height: 48)
            let stops = edges.stops(line: line, viewport: 700)
            #expect(!stops.isEmpty)
            #expect(edges.radius(line: line, viewport: 700) == 0)
            let outer = try #require(y == 0 ? stops.first : stops.last)
            #expect(outer.color == RColor.textPrimary.opacity(0))
        }
        #expect(edges.fade(y: 16, viewport: 700) == 0.5)
        #expect(edges.fade(y: 676, viewport: 700) == 0.5)
        let spanning = edges.stops(line: CGRect(x: 0, y: 0, width: 346, height: 700), viewport: 700)
        for boundary in [32.0 / 700, 652.0 / 700] {
            #expect(spanning.contains { abs($0.location - boundary) < 0.0001 && $0.color == RColor.textPrimary.opacity(1) })
        }
        #expect(RProgressiveBlurStyle.transcriptTop.maxRadius == 0)
        #expect(RProgressiveBlurStyle.transcriptBottom.maxRadius == 0)
        #expect(TranscriptEdges(reduceTransparency: true).stops(line: CGRect(x: 0, y: 0, width: 346, height: 87), viewport: 700).isEmpty)
        #expect(TranscriptEdges(accessibilitySize: true).stops(line: CGRect(x: 0, y: 0, width: 346, height: 87), viewport: 700).isEmpty)
    }

    @Test("episodes request a page covering the shell instead of an inset sheet")
    func episodeDetent() {
        #expect(AppRoutes.detent(for: .episode(id: "fixture")) == .page)
        #expect(RSheetDetent.page.height(in: 812) == 812)
    }

    @Test("17 Pro: the transcript gains at least 60pt and meets the correction pill")
    func transcriptRoom() {
        let _: any SwiftUI.Layout = PlayerSheetLayout()
        // 874pt screen, 62pt status bar and 34pt home indicator. Intrinsic section heights
        // stay the same; the old panel also reserved its grabber.
        let safeHeight: CGFloat = 874 - 62 - 34
        let heights: [CGFloat] = [34, 0, 36, 40, 64]
        let frames = PlayerSheetLayout.frames(in: CGSize(width: 402, height: safeHeight), heights: heights)
        let oldPanelChrome: CGFloat = 10 + 10 + 5 + 18
        let oldStackGaps: CGFloat = 4 + 16 + 20 + 24
        let oldTranscript = safeHeight - oldPanelChrome - heights.reduce(0, +) - oldStackGaps
        #expect(frames[1].height - oldTranscript >= 60)
        #expect(frames[1].minY >= frames[0].maxY)
        #expect(frames[1].maxY == frames[2].minY)
    }
}
