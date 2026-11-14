@testable import Retrospect
import Testing

/// G5: one "try again" pill, and T4: the connect/reconnect pill's words.
struct RTryAgainPillTests {
    @Test("the retry pill says try again, in lowercase")
    func words() {
        #expect(RTryAgainPill.title == "try again")
    }

    @Test("a source that stopped working says reconnect, others connect")
    func connectWords() {
        #expect(RSourceRowConnectPill(source: "podcasts", reconnect: true, fixedWidth: true, action: {}).accessibilityWord == "reconnect")
        #expect(RSourceRowConnectPill(source: "podcasts", action: {}).accessibilityWord == "connect")
    }
}
