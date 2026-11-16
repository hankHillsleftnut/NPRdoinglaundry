@testable import Retrospect
import SwiftUI
import Testing

/// SI.fidelity: the splash, the invite gate and "you're in" against what Paper draws.
@MainActor
struct SignInFidelityTests {
    @Test("a live screen has no Google button: no Google sign-in exists yet")
    func liveHasNoGoogle() {
        #expect(SignInScreen.offersGoogle(sampleTaps: false) == false)
        let screen = SignInScreen(model: SignInModel.sample(.splash), sampleTaps: false)
        #expect(screen.googleAction == nil)
    }

    #if DEBUG // sample taps and `sampleGoogle` exist only in Debug builds
    @Test("on sample taps (-Flow sample, the launcher) Continue with Google is there (decision 12)")
    func sampleHasGoogle() {
        #expect(SignInScreen.offersGoogle(sampleTaps: true))
        let screen = SignInScreen(model: SignInModel.sample(.splash), sampleTaps: true)
        #expect(screen.googleAction != nil)
    }

    @Test("the sample Google tap signs the sample person in, once")
    func sampleGoogleSignsIn() async {
        let model = SignInModel(look: .splash, coordinator: SampleSignIn(sleep: { _ in }))
        var handed: [String?] = []
        model.onSignedIn = { name, _ in handed.append(name) }
        await SignInScreen.sampleGoogle(model)
        #expect(handed == ["sam"])
        // signed in: the buttons no longer rest, so a second tap does nothing
        await SignInScreen.sampleGoogle(model)
        #expect(handed.count == 1)
    }
    #endif

    @Test("the orbs carry Paper's four sample names at Paper's places")
    func orbNames() {
        #expect(RYouMapRest.names.map(\.0) == ["maya", "running", "the river", "work"])
        #expect(RYouMapRest.names.map(\.1) == [
            CGPoint(x: 100, y: 86), CGPoint(x: 293, y: 113), CGPoint(x: 303, y: 218), CGPoint(x: 110, y: 266),
        ])
    }

    @Test("the gift band is Paper's three lights (2IUL-0) in their places and strengths, spread wider so they mesh (F319)")
    func giftBand() {
        let blobs = RTicketGift.blobs
        #expect(blobs.count == 3)
        #expect(blobs.map(\.strength) == [1, 0.8, 0.45])
        #expect(blobs.map(\.at) == [UnitPoint(x: 0.85, y: 0.1), UnitPoint(x: 0.15, y: 0.9), UnitPoint(x: 0.55, y: 0.45)])
        // wider than Paper's 0.8 × 0.9, 0.7 × 0.8 and 0.45 × 0.4, and each fades out at (or nearly at) its own edge
        #expect(blobs[0].radiusX > 0.8 && blobs[0].radiusY > 0.9 && blobs[0].fade > 0.7)
        #expect(blobs[1].radiusX > 0.7 && blobs[1].radiusY > 0.8 && blobs[1].fade > 0.75)
        #expect(blobs[2].radiusX > 0.45 && blobs[2].radiusY > 0.4)
    }

    @Test("F319: a full-size ticket's band is taller, so the headline sits evenly between the label and the perforation")
    func ticketFaceRhythm() {
        let full = TicketGeometry(width: 354, compact: false)
        #expect(full.meshHeight == 126)
        #expect(full.perforationY == 264)
        // the short ticket is as it was
        #expect(TicketGeometry(width: 327, compact: true).meshHeight == 104)
    }
}
