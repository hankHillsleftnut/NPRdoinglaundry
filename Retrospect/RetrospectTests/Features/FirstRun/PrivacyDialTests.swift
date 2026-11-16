@testable import Retrospect
import SwiftUI
import Testing

/// Change 47 (F151, F222, F229): tapping the privacy icon turns a safe's dial. By default the page is the
/// original icon with no extra rings; on the tap hairline rings grow out, the dial turns notch by notch (a click
/// each), "locked." shows, and then the rings fade and the page is as it was.
struct PrivacyDialTests {
    @Test("the dial's turns click through one notch per 10°")
    func notches() {
        #expect(PrivacyDial.turns == [140, -90, 50])
        #expect(PrivacyDial.notch == 10)
        #expect(PrivacyDial.notchCount == 28)
    }

    @Test("its line, said once the dial rests")
    func line() {
        #expect(PrivacyDial.line == "locked. it stays yours.")
    }

    @Test("rings only while it plays: none at rest, three while open")
    func ringsOnlyOnTap() {
        #expect(PrivacyDial.rings(open: false) == 0)
        #expect(PrivacyDial.rings(open: true) == 3)
    }
}

/// F276 (changes 2, 3): the dial plays by itself once the page is up, and the text never moves while it plays.
struct PrivacyDialAutoplayTests {
    @Test("it plays by itself shortly after the page arrives")
    func autoplays() {
        #expect(PrivacyDial.autoplayDelay > 0)
        #expect(PrivacyDial.autoplayDelay < 1.5)
    }
}

/// F276 (change 3): the description keeps its height while the dial's shorter line shows, so the title above it and
/// the orb never move.
@MainActor
struct PrivacyDescriptionTests {
    @Test("as tall saying the dial's line as showing the description, at every reading width")
    func heightHolds() {
        for width in [CGFloat(280), 354, 402] {
            let resting = UIHostingController(rootView: PrivacyDescription(saying: false))
                .sizeThatFits(in: CGSize(width: width, height: .infinity))
            let saying = UIHostingController(rootView: PrivacyDescription(saying: true))
                .sizeThatFits(in: CGSize(width: width, height: .infinity))
            #expect(resting.height > 0)
            #expect(abs(resting.height - saying.height) < 0.5, "width \(width): \(resting.height) vs \(saying.height)")
        }
    }
}
