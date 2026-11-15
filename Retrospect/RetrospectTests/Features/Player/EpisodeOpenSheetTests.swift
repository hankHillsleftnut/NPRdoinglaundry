@testable import Retrospect
import SwiftUI
import Testing

/// P.load-box (change 10, F113): the episode's sheet while the episode is on its way. The loading state is drawn on
/// the sheet's own surface: it never paints a surface of its own, so no box of another colour can show.
@MainActor
struct EpisodeOpenSheetTests {
    /// The sheet rendered alone, with nothing behind it: whatever it paints is what would cover the host's surface.
    private func alpha(of view: some View, at point: CGPoint, size: CGSize = CGSize(width: 393, height: 760)) throws -> UInt8 {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = 1
        renderer.isOpaque = false
        let image = try #require(renderer.cgImage)
        var pixel: [UInt8] = [0, 0, 0, 0]
        let context = try #require(CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: -point.x, y: point.y - CGFloat(image.height) + 1, width: CGFloat(image.width), height: CGFloat(image.height)))
        return pixel[3]
    }

    @Test("while the episode loads, the sheet paints no surface of its own where the words will be")
    func loadingPaintsNoBox() throws {
        let sheet = EpisodeOpenSheet(model: nil, title: "the week you stopped rushing", onCollapse: {})
        // the middle of the words' place, and its edges: nothing is drawn there before the loading lines' delay
        for point in [CGPoint(x: 196, y: 300), CGPoint(x: 4, y: 200), CGPoint(x: 388, y: 420)] {
            #expect(try alpha(of: sheet, at: point) == 0, "painted at \(point)")
        }
    }

    @Test("the header is the library's title until the episode answers with its own")
    func titles() {
        #expect(EpisodeOpenSheet.shownTitle(loaded: nil, library: "the week") == "the week")
        #expect(EpisodeOpenSheet.shownTitle(loaded: "", library: "the week") == "the week")
        #expect(EpisodeOpenSheet.shownTitle(loaded: "the river", library: "the week") == "the river")
        #expect(EpisodeOpenSheet.shownTitle(loaded: nil, library: nil).isEmpty)
        #expect(EpisodeOpenSheet.shareText(loaded: nil, library: "the week") == "the week · retrospect")
        #expect(EpisodeOpenSheet.shareText(loaded: nil, library: nil) == "retrospect")
    }

    @Test("the controls wait on a player that has nothing loaded and cannot be started")
    func waitingPlayback() async {
        let waiting = EpisodeOpenSheet.WaitingPlayback()
        #expect(waiting.state == .buffering)
        #expect(waiting.item == nil)
        waiting.play()
        await waiting.load(Flows.PlaybackItem(id: "e1", kind: .episode, title: "x", parts: [], durationSeconds: 60))
        #expect(waiting.state == .buffering)
        #expect(waiting.item == nil)
        #expect(RTransport.look(for: waiting.state).buffering)
    }

    @Test("the chevron leaves at every stage of the open")
    func collapseAlwaysLeaves() {
        var left = 0
        EpisodeOpenSheet.collapse(model: nil) { left += 1 }
        #expect(left == 1)
    }
}
