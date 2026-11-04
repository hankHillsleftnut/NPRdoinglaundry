import SwiftUI
@testable import Retrospect
import Testing
import UIKit

/// P.state-coverage: the state haptics map onto the tokens they replaced, offline stays quiet, and each
/// event fires once per change (the rules the journal and the bubbles now call).
@MainActor
struct RFeedbackTests {
    @Test("the map: landed is confirm, failed is error, offline is quiet, listen start/stop keep their tokens")
    func map() {
        #expect(RFeedback.haptic(for: .landed) == RHaptic.confirm)
        #expect(RFeedback.haptic(for: .failed) == RHaptic.error)
        #expect(RFeedback.haptic(for: .offline) == nil)
        #expect(RFeedback.haptic(for: .listenStart) == RHaptic.listenStart)
        #expect(RFeedback.haptic(for: .listenStop) == RHaptic.listenStop)
        #expect(RFeedback.Event.allCases.count == 5)
    }

    @Test("landed fires once for the entry that arrives, never for a thread loaded already sent or an unchanged render")
    func landedRule() {
        #expect(RFeedback.landedFires(old: nil, new: "e1"))
        #expect(RFeedback.landedFires(old: "e1", new: "e2"))
        #expect(!RFeedback.landedFires(old: "e1", new: "e1"))
        #expect(!RFeedback.landedFires(old: nil, new: nil))
        #expect(!RFeedback.landedFires(old: "e1", new: nil))
    }

    @Test("failed fires when a send turns notSent, not on a repeat; a retry that fails again goes through sending first")
    func failedRule() {
        #expect(RFeedback.failedFires(old: false, new: true))
        #expect(!RFeedback.failedFires(old: true, new: true))
        #expect(!RFeedback.failedFires(old: true, new: false))
        #expect(!RFeedback.failedFires(old: false, new: false))
    }

    @Test("offline fires once when the page goes offline, not when it comes back")
    func offlineRule() {
        #expect(RFeedback.offlineFires(old: false, new: true))
        #expect(!RFeedback.offlineFires(old: true, new: false))
        #expect(!RFeedback.offlineFires(old: false, new: false))
    }

    /// A hosted flag, outside SwiftUI so the test can flip it.
    @MainActor
    final class Box {
        var failing = false
    }

    private struct Probe: View {
        @State var flag = false
        let events: [RFeedback.Event]
        let onFlag: (Binding<Bool>) -> Void
        var body: some View {
            let _ = onFlag($flag)
            Color.clear
                .rFeedback(events[0], trigger: flag, when: RFeedback.failedFires)
        }
    }

    @Test("hosted: the modifier records the event once per change, offline records with no haptic, an unchanged render records nothing")
    func hostedSpy() async throws {
        let spy = RFeedback.Spy()
        RFeedback.spy = spy
        defer { RFeedback.spy = nil }
        var binding: Binding<Bool>?
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        window.rootViewController = UIHostingController(rootView: Probe(events: [.offline]) { binding = $0 })
        window.makeKeyAndVisible()
        for _ in 0 ..< 100 where binding == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        let flag = try #require(binding)
        try await Task.sleep(for: .milliseconds(150))
        #expect(spy.events.isEmpty, "a first render records nothing")
        flag.wrappedValue = true
        for _ in 0 ..< 100 where spy.events.isEmpty {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(spy.events == [.offline])
        flag.wrappedValue = true // no change
        try await Task.sleep(for: .milliseconds(150))
        #expect(spy.events == [.offline])
        #expect(RFeedback.haptic(for: .offline) == nil)
    }
}
