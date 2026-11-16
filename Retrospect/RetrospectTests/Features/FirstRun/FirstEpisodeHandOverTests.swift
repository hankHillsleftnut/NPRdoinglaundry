@testable import Retrospect
import SwiftUI
import Testing

/// Change 49 (F154, F223): the playing first episode's sheet collapses up into the paywall's mini player and pulls
/// the paywall up behind it, as one move; it lands a little low and springs up to rest (so the bounce never reaches
/// the status bar), with a haptic on the settle. Reduce Motion: a short cross-fade, no landing.
struct FirstEpisodeHandOverTests {
    @Test("the collapse is slower than the sheet and never overshoots; the landing is below its place, then springs up")
    func motionValues() {
        #expect(FirstEpisodeHandOver.collapseResponse > RNumber.motionSpringSheetResponse)
        #expect(FirstEpisodeHandOver.collapseDamping == 1)
        #expect(FirstEpisodeHandOver.landing > 0, "lands below its place, so the spring's overshoot stays under the status bar")
        #expect(FirstEpisodeHandOver.landing == RDimension.space4)
    }

    @Test("Reduce Motion: no landing offset")
    func reduceMotion() {
        #expect(FirstEpisodeHandOver.landing(reduceMotion: true) == 0)
        #expect(FirstEpisodeHandOver.landing(reduceMotion: false) == RDimension.space4)
    }

    @Test("the landing and its haptic play only when a sheet was handed over, and never with Reduce Motion")
    func landsOnlyAfterAHandOver() {
        #expect(FirstEpisodeHandOver.lands(handedOver: true, reduceMotion: false))
        #expect(!FirstEpisodeHandOver.lands(handedOver: false, reduceMotion: false), "a relaunch onto the paywall, or a paywall outside the first run")
        #expect(!FirstEpisodeHandOver.lands(handedOver: true, reduceMotion: true))
        #expect(!FirstEpisodeHandOver.lands(handedOver: false, reduceMotion: true))
    }

    @Test("the sheet and the mini player share one id, so they are one object moving")
    func sharedIdentity() {
        #expect(FirstEpisodeHandOver.id == "firstEpisode.player")
    }
}
