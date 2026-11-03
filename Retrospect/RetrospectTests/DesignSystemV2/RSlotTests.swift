@testable import Retrospect
import SwiftUI
import Testing
import UIKit

@MainActor
struct RSlotTests {
    @Test("slot identifiers have exactly one prefix")
    func identifier() {
        #expect(RSlot.identifier("journal.thread") == "slot.journal.thread")
        #expect(RSlot.identifier("slot.journal.thread") == "slot.journal.thread")
    }

    @Test("scrolling slot frames are intersected with the visible viewport")
    func viewportIntersection() {
        let viewport = CGRect(x: 0, y: 120, width: 402, height: 500)
        let longThread = CGRect(x: -10, y: -300, width: 430, height: 1200)
        #expect(RSlot.visibleFrame(longThread, viewport: viewport) == viewport)
        let shortSkeleton = CGRect(x: 0, y: 122, width: 402, height: 300)
        #expect(RSlot.visibleFrame(shortSkeleton, viewport: viewport) == shortSkeleton)
        #expect(RSlot.visibleFrame(shortSkeleton, viewport: nil) == shortSkeleton)
        #expect(RSlot.visibleFrame(CGRect(x: 0, y: 900, width: 402, height: 100), viewport: viewport) == .zero)
    }

    @Test("the slot occupies the skeleton frame during delay, shimmer and still working")
    func stableLoadingFrame() {
        for phase in [RLoadingPhase.waiting, .skeleton, .stillWorking] {
            let host = UIHostingController(rootView: RLoadingSlot(phase: phase, slot: "journal.thread") {
                Color.clear.frame(height: 200)
            })
            let size = host.sizeThatFits(in: CGSize(width: 402, height: 1000))
            #expect(size.height == 200)
        }
    }
}
