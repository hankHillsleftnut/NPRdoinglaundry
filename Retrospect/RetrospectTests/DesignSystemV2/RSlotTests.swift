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

    @Test("declaring a slot preserves the view's layout")
    func preservesLayout() {
        let view = Text("slot content").padding()
        let plain = UIHostingController(rootView: view)
        let declared = UIHostingController(rootView: view.rSlot("journal.thread"))
        let proposal = CGSize(width: 402, height: 1000)
        #expect(plain.sizeThatFits(in: proposal) == declared.sizeThatFits(in: proposal))
    }
}
