@testable import Retrospect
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
        #expect(PrivacyDial.line == "locked. only you have the combination.")
    }

    @Test("rings only while it plays: none at rest, three while open")
    func ringsOnlyOnTap() {
        #expect(PrivacyDial.rings(open: false) == 0)
        #expect(PrivacyDial.rings(open: true) == 3)
    }
}
