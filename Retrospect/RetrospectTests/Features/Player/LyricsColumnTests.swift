import Observation
@testable import Retrospect
import SwiftUI
import Testing
import UIKit

/// P.lyrics (changes 12 and 13, F114 F116 F123 F247, Paper board 3 option B): the brief reads like lyrics.
@MainActor
struct LyricsColumnTests {
    @Test("the line being read is bright; every other line, read or to come, is much fainter")
    func playingLineStandsOut() {
        let look = LyricsLook()
        #expect(look.ink(line: 2, current: 2) == .playing)
        #expect(look.ink(line: 1, current: 2) == .around)
        #expect(look.ink(line: 3, current: 2) == .around)
        #expect(LyricsLook.Ink.playing.color == RColor.textPrimary)
        #expect(LyricsLook.Ink.around.color == RColor.textDisabled)
    }

    @Test("with no line being read, every line is readable")
    func noLineBeingRead() {
        #expect(LyricsLook().ink(line: 0, current: nil) == .resting)
        #expect(LyricsLook.Ink.resting.color == RColor.textSecondary)
    }

    @Test("F247: the line being read lifts only a little, 1.04–1.08×, never a big jump")
    func subtleLift() {
        let look = LyricsLook()
        #expect(look.lift >= 1.04 && look.lift <= 1.08)
        #expect(look.lift == CGFloat(RNumber.motionScaleLyricLine))
        #expect(look.scale(progress: 0) == 1)
        #expect(look.scale(progress: 1) == look.lift)
        #expect(look.scale(progress: 1.2) == look.lift)
    }

    @Test("lifted, a line fits its row; the row never changes size, so the glide never fights a re-layout (F248)")
    func liftStaysInItsRow() {
        let look = LyricsLook()
        let column: CGFloat = 362
        #expect(abs(look.wrapWidth(column: column) * look.lift - column) < 0.001)
        for step in 0 ... 20 {
            let progress = Double(step) / 20
            #expect(87 * look.scale(progress: progress) <= look.rowHeight(line: 87) + 0.001)
        }
        #expect(look.rowHeight(line: 87) == 87 * look.lift)
    }

    @Test("F247: size and brightness on one spring with no bounce, as fast as the glide; the glide unchanged")
    func motion() {
        let look = LyricsLook()
        #expect(look.emphasis == RMotion.lyricLine)
        #expect(look.glide == RMotion.standard(RNumber.motionDurationTranscriptFollow))
    }

    @Test("Reduce Motion: no lift, no glide, a 140 ms cross-fade of the ink")
    func reduceMotion() {
        let look = LyricsLook(reduceMotion: true)
        #expect(look.lift == 1)
        #expect(look.glide == nil)
        #expect(look.emphasis == RMotion.standard(RNumber.motionDurationFast))
    }

    @Test("the line being read sits a third of the way down, and the last line can get there")
    func followPlace() {
        let look = LyricsLook()
        #expect(look.followAnchor.y > 0.2 && look.followAnchor.y < 0.45)
        #expect(look.followRoom(column: 600) == 600 * (1 - look.followAnchor.y))
    }

    @Test("accessibility sizes: the line being read is brought to the top of the column")
    func accessibilitySizes() {
        let look = LyricsLook(accessibilitySize: true)
        #expect(look.followAnchor == .top)
        #expect(look.followRoom(column: 600) == 600)
    }

    @Test("a touch pauses the follow; it resumes after followResume without a touch")
    func followPausesOnTouch() {
        var follow = LyricsFollow()
        let start = Date(timeIntervalSinceReferenceDate: 0)
        #expect(follow.follows(at: start))
        follow.touched(at: start)
        #expect(!follow.follows(at: start))
        follow.released(at: start)
        #expect(!follow.follows(at: start.addingTimeInterval(RNumber.motionDurationFollowResume - 0.1)))
        #expect(follow.follows(at: start.addingTimeInterval(RNumber.motionDurationFollowResume)))
        // a finger still down never resumes
        follow.touched(at: start)
        #expect(!follow.follows(at: start.addingTimeInterval(60)))
    }

    @Test("tracking a held finger cancels a pending follow and restarts the delay only after release")
    func trackingPausesPendingResume() {
        var follow = LyricsFollow()
        let start = Date(timeIntervalSinceReferenceDate: 0)
        #expect(follow.phaseChanged(from: .idle, to: .interacting, at: start) == .pause)
        #expect(follow.phaseChanged(from: .interacting, to: .decelerating, at: start) == .none)
        #expect(follow.phaseChanged(from: .decelerating, to: .idle, at: start) == .resume)

        let touchedAgain = start.addingTimeInterval(RNumber.motionDurationFollowResume - 0.1)
        #expect(follow.phaseChanged(from: .idle, to: .tracking, at: touchedAgain) == .pause)
        #expect(follow.touching)
        let released = start.addingTimeInterval(RNumber.motionDurationFollowResume + 60)
        #expect(!follow.follows(at: released), "the previous timer cannot resume while the finger is held still")

        #expect(follow.phaseChanged(from: .tracking, to: .idle, at: released) == .resume)
        #expect(!follow.follows(at: released.addingTimeInterval(RNumber.motionDurationFollowResume - 0.1)))
        #expect(follow.follows(at: released.addingTimeInterval(RNumber.motionDurationFollowResume)))
    }

    @Test("a masked lyric keeps its content identity when it becomes current and loses the edge fade")
    func edgeMaskKeepsRowIdentity() async throws {
        let state = MaskState()
        let edges = TranscriptEdges()
        #expect(!edges.stops(line: MaskProbe.line, viewport: MaskProbe.viewport).isEmpty)
        #expect(edges.stops(line: MaskProbe.line, viewport: MaskProbe.viewport, isCurrent: true).isEmpty)

        let hosting = UIHostingController(rootView: MaskProbe(state: state))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: MaskProbe.viewport))
        window.rootViewController = hosting
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        for _ in 0 ..< 50 where state.samples.isEmpty {
            hosting.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(try #require(state.samples.first).current == false)

        for current in [true, false] {
            let previousCount = state.samples.count
            state.isCurrent = current
            for _ in 0 ..< 50 where state.samples.count == previousCount {
                hosting.view.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(10))
            }
            let sample = try #require(state.samples.last)
            #expect(state.samples.count > previousCount)
            #expect(sample.current == current)
        }
        #expect(Set(state.samples.map(\.identity)).count == 1, "changing the edge fade must not replace the animated row")
    }

    @MainActor @Observable
    fileprivate final class MaskState {
        var isCurrent = false
        var samples: [(current: Bool, identity: UUID)] = []
    }

    private struct MaskProbe: View {
        static let line = CGRect(x: 0, y: 0, width: 346, height: 87)
        static let viewport: CGFloat = 700
        let state: MaskState

        var body: some View {
            IdentityProbe(isCurrent: state.isCurrent) { current, identity in
                state.samples.append((current, identity))
            }
            .modifier(LyricEdgeMask(stops: TranscriptEdges().stops(
                line: Self.line, viewport: Self.viewport, isCurrent: state.isCurrent
            )))
        }
    }

    private struct IdentityProbe: View {
        let isCurrent: Bool
        let observe: (Bool, UUID) -> Void
        @State private var identity = UUID()

        var body: some View {
            Text("the line being read")
                .onChange(of: isCurrent, initial: true) { _, current in
                    observe(current, identity)
                }
        }
    }
}
