import Foundation
@testable import Retrospect
import Testing

/// PC-2, the player sheet in episode mode (Paper 1FV9-0), on the sample weekly episode.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct EpisodePlayerTests {
    private let clock = TestClock()

    private func model(_ scenario: Flows.PlaybackScenario) -> PlayerSheetModel {
        PlayerSheetModel(
            playback: SamplePlayback(scenario: scenario, clock: clock),
            transcript: SampleEpisodeTranscript.weekly,
            onCollapse: {}
        )
    }

    @Test("as drawn: playing at 04:12 in chapter 2 of 4, 07:18 left, on the third line, with Paper's title")
    func asDrawn() throws {
        let sheet = model(.weeklyEpisodeStill)
        #expect(sheet.state == .playing)
        #expect(sheet.playback.position == 252)
        #expect(sheet.playback.currentPart == 1)
        #expect(sheet.currentLine == 2)
        #expect(sheet.title == "the week you kept choosing the river")
        let duration = try #require(sheet.playback.duration)
        #expect(ScrubberWords.clock(sheet.playback.position) == "04:12")
        #expect(ScrubberWords.remaining(duration - sheet.playback.position) == "\u{2212}07:18")
        let parts = try #require(sheet.playback.item?.parts)
        #expect(parts.count == 4)
        #expect(ScrubberWords.partName(1, of: parts.count, title: parts[1].title, style: .counted) == "2 of 4 · the river")
    }

    @Test("the five lines are Paper's, in order, and only the line being read is lit")
    func linesAndLitLine() {
        #expect(SampleEpisodeTranscript.weekly.lines.map(\.text) == SamplePlayback.weeklyLines)
        #expect(SampleEpisodeTranscript.weekly.isTimed)
        let sheet = model(.weeklyEpisodeStill)
        sheet.playback.seek(to: 150)
        #expect(sheet.currentLine == 1)
        sheet.playback.seek(to: 0)
        #expect(sheet.currentLine == 0)
        // chapter 2 and its first line start together: the lit line and the scrubber's chapter agree
        sheet.playback.seek(to: 176)
        #expect(sheet.currentLine == 2)
        #expect(sheet.playback.currentPart == 1)
        sheet.playback.seek(to: 175.9)
        #expect(sheet.currentLine == 1)
        #expect(sheet.playback.currentPart == 0)
        sheet.playback.seek(to: 300)
        #expect(sheet.currentLine == 3)
        sheet.playback.seek(to: 690)
        #expect(sheet.currentLine == 4)
        #expect(sheet.state == .ended)
    }

    @Test("the downloaded stretch ends inside chapter 2, as drawn; the tease stays fully downloaded")
    func buffered() throws {
        let weekly = SamplePlayback(scenario: .weeklyEpisodeStill, clock: clock)
        let fraction = try #require(weekly.buffered)
        #expect(abs(fraction - 391.0 / 690.0) < 0.0001)
        #expect(SamplePlayback(scenario: .teaseStill, clock: clock).buffered == 1)
    }

    @Test("a weekly player that loads another episode reports that episode's download, never the weekly's")
    func bufferedFollowsTheLoadedEpisode() async {
        let player = SamplePlayback(scenario: .weeklyEpisodeStill, clock: clock)
        await player.load(SamplePlayback.tease)
        #expect(player.buffered == 1)
    }

    @Test("the weekly episode plays from 04:12 on the clock")
    func playsFromTheLitLine() {
        let sheet = model(.weeklyEpisode)
        #expect(sheet.state == .playing)
        #expect(sheet.playback.position == SamplePlayback.weeklyLitLine)
    }

    @Test("ON-11 is untouched: the sheet names the part by its title alone and its lines are not tappable by default")
    func teaseDefaults() {
        let sheet = PlayerSheet(model: PlayerSheetModel(
            playback: SamplePlayback(scenario: .teaseStill, clock: clock),
            transcript: SampleTranscript.tease,
            onCollapse: {}
        ))
        #expect(sheet.partLabel == .title)
        #expect(sheet.onTapLine == nil)
    }

    @Test("PC-2 is in the launcher with Paper's one drawn state, live and held still, and a line tap hands over to why this is here")
    func launcher() {
        let screen = ScreenRegistry.groupScreens.first { $0.id == "PC-2" }
        // Paper's drawn state (live and still), then the open as the app shows it (P.load-box): loading, then the words;
        // `attached` is F317: an episode the player already holds opens with its words from the first frame
        #expect(screen?.states == ["playing", "playing-still", "opening", "opening-fast", "loading", "attached"])
        #expect(EpisodePlayerExit.whyThisIsHere(line: 2).standIn == "why this is here · line 3")
        for scenario in EpisodePlayerScenario.allCases {
            #expect(SamplePlayback.weeklyScenarios.contains(scenario.playback))
        }
    }

    // Paper 1FV9-0's column is 513 tall; its five lines sit at 24, 102, 209, 316 and 394 (1FWZ-0 … 1FWV-0),
    // 58, 87, 87, 58 and 58 tall.
    private static let column: CGFloat = 513
    private static let lines: [CGRect] = [(24, 58), (102, 87), (209, 87), (316, 58), (394, 58)].map {
        CGRect(x: 0, y: $0.0, width: 346, height: $0.1)
    }

    @Test("short fades touch the first line; lines inside the column stay fully visible")
    func edgesSoftenOnlyTowardTheEdge() throws {
        let edges = TranscriptEdges()
        let first = edges.softness(line: Self.lines[0], viewport: Self.column)
        #expect(try #require(first.first) == 0.25)
        #expect(try #require(first.last) == 0)
        #expect(first == first.sorted(by: >))
        #expect(Self.lines[1 ... 4].allSatisfy { edges.softness(line: $0, viewport: Self.column).isEmpty })
        #expect(edges.radius(line: Self.lines[0], viewport: Self.column) == 0)
        #expect(edges.radius(line: Self.lines[4], viewport: Self.column) == 0)
    }

    @Test("the line being read never softens, wherever it sits (QA batch 6: tease-ended, SE, AX3)")
    func currentLineStaysSharp() {
        let edges = TranscriptEdges()
        #expect(edges.softness(line: Self.lines[0], viewport: Self.column, isCurrent: true).isEmpty)
        #expect(edges.softness(line: Self.lines[4], viewport: Self.column, isCurrent: true).isEmpty)
        #expect(edges.stops(line: Self.lines[4], viewport: Self.column, isCurrent: true).isEmpty)
    }

    @Test("the masks run the whole line, with samples and exact ramp boundaries")
    func masksCoverTheLine() {
        let edges = TranscriptEdges()
        let soft = edges.stops(line: Self.lines[0], viewport: Self.column)
        #expect(soft.count >= TranscriptEdges.samples + 1)
        #expect(soft.first?.location == 0)
        #expect(soft.last?.location == 1)
    }

    @Test("the words fade into the surface linearly at each edge and stay opaque inside")
    func fadeTowardTheEdges() {
        let edges = TranscriptEdges()
        #expect(edges.fade(y: 0, viewport: Self.column) == 1)
        #expect(edges.fade(y: Self.column, viewport: Self.column) == 1)
        #expect(edges.fade(y: RDimension.space8, viewport: Self.column) == 0)
        #expect(edges.fade(y: Self.column / 2, viewport: Self.column) == 0)
        #expect(edges.fade(y: 16, viewport: Self.column) == 0.5)
    }

    @Test("the ramp: full only near the edge, sharp at each band's inner edge")
    func edgesEase() {
        let edges = TranscriptEdges()
        #expect(edges.strength(y: 0, viewport: Self.column) == 1)
        #expect(edges.strength(y: RDimension.space8, viewport: Self.column) == 0)
        #expect(edges.strength(y: Self.column - RDimension.space12, viewport: Self.column) == 0)
        #expect(edges.strength(y: Self.column, viewport: Self.column) == 1)
    }

    @Test("Reduce Transparency: no line receives a fade")
    func reduceTransparencySoftensNothing() {
        let edges = TranscriptEdges(reduceTransparency: true)
        #expect(Self.lines.allSatisfy { edges.softness(line: $0, viewport: Self.column).isEmpty })
    }

    @Test("the short fades use the same tokens at either height")
    func compactBands() {
        #expect(TranscriptEdges(compact: true).strength(y: 70, viewport: Self.column) == 0)
        #expect(TranscriptEdges().strength(y: 70, viewport: Self.column) == 0)
    }

    @Test("SE (QA batch 8): the column centres the line being read, every line it moves to, the tease's last too")
    func seFollowsTheLineBeingRead() {
        let se = TranscriptEdges(compact: true)
        let weekly = SampleEpisodeTranscript.weekly
        #expect(se.followedLine(current: 2, in: weekly) == weekly.lines[2].id)
        let tease = SampleTranscript.tease
        #expect(se.followedLine(current: tease.lines.count - 1, in: tease) == tease.lines.last?.id)
        #expect(se.followedLine(current: nil, in: weekly) == nil)
        #expect(se.followedLine(current: 99, in: weekly) == nil)
        // and the line being read never softens there, wherever it lands, even in the bottom band
        let inBand = CGRect(x: 0, y: 190, width: 300, height: 87)
        #expect(se.softness(line: inBand, viewport: 300, isCurrent: true).isEmpty)
    }

    @Test("17 Pro (F56): the line being read is followed too, so a long transcript never leaves it out of view")
    func proFollowsTheLineBeingRead() {
        let weekly = SampleEpisodeTranscript.weekly
        #expect(TranscriptEdges().followedLine(current: 2, in: weekly) == weekly.lines[2].id)
        #expect(TranscriptEdges().followedLine(current: nil, in: weekly) == nil)
        #expect(TranscriptEdges().followAnchor == .center)
    }

    @Test("SE and 17 Pro (F56) leave the bottom band as room under the last line, so it can rise out of it")
    func bottomRoom() {
        #expect(TranscriptEdges().followRoom(column: 513) == RDimension.space12)
        #expect(TranscriptEdges(compact: true).followRoom(column: 300) == RDimension.space12)
        #expect(TranscriptEdges(compact: true).followAnchor == .center)
    }

    @Test("AX3 on both phones (QA batch 9): the line being read is followed to the top of the column, whole; nothing softens")
    func accessibilitySizes() {
        for compact in [false, true] {
            let ax = TranscriptEdges(compact: compact, accessibilitySize: true)
            let weekly = SampleEpisodeTranscript.weekly
            #expect(ax.followedLine(current: 2, in: weekly) == weekly.lines[2].id)
            let tease = SampleTranscript.tease
            #expect(ax.followedLine(current: tease.lines.count - 1, in: tease) == tease.lines.last?.id)
            // its first row lands at the top of the column, so no row is cut under the header
            #expect(ax.followAnchor == .top)
            // a whole column of room, so even the last line can reach the top
            #expect(ax.followRoom(column: 420) == 420)
            // no line softens (the bands are off at accessibility sizes)
            #expect(Self.lines.allSatisfy { ax.softness(line: $0, viewport: Self.column).isEmpty })
        }
    }
}
