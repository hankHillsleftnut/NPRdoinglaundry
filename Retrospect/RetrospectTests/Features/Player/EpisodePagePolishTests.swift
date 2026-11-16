@testable import Retrospect
import SwiftUI
import Testing

@MainActor
struct EpisodePagePolishTests {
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

    @Test("F317: the player and the brief arrive in place with their content fading in; every other sheet rises")
    func arrivals() {
        #expect(AppRoutes.arrival(for: .episode(id: "fixture")) == .inPlace)
        #expect(AppRoutes.arrival(for: .brief(id: nil)) == .inPlace)
        #expect(AppRoutes.arrival(for: .signOut) == .rise)
        // the brief is the sheet it was before F313 (a full sheet with its grabber), the episode the page
        #expect(AppRoutes.detent(for: .brief(id: nil)) == .full)
    }

    @Test("F317: a brief the player holds is shown from the player's own parts, with no request")
    func briefFromThePlayer() {
        let item = Flows.PlaybackItem(
            id: "b1", kind: .brief, title: "today's brief",
            parts: [.init(id: 0, title: nil, text: "Morning. Short one today. One thing moved.", startSeconds: 0)],
            durationSeconds: 60
        )
        let content = AppDestinations.Journal.briefContent(of: item)
        #expect(content == BriefSheetContent(kind: .brief(parts: [
            .init(title: "Morning", why: nil, source: nil, text: "Morning. Short one today. One thing moved."),
        ])))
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
