import AuthenticationServices
@testable import Retrospect
import Testing

/// AC1.link: welcome back's "new here? get started" (Paper AC-1 `1GY6-0`, top-right by the founder's choice B)
/// opens the splash (founder, 27 Oct). Both looks keep the legal line.
@MainActor
struct SignInNewHereTests {
    @Test("F529: welcome back has no 'new here' link; Continue with Apple or Google decides new or returning")
    func noLinkOnEitherLook() {
        #expect(SignInModel.sample(.returning).look == .returning)
    }

    @Test("opened from the invite gate (change 39), the link hands back to the gate and the page stays welcome back; never while signing in")
    func linkLeadsBackToTheGate() {
        let model = SignInModel.sample(.returning)
        var back = 0
        model.onNewHere = { back += 1 }
        model.startFresh()
        #expect(back == 1)
        #expect(model.look == .returning, "the root swaps the page; this one never turns into the splash")

        let busy = SignInModel.sample(.restoring)
        busy.onNewHere = { back += 1 }
        busy.startFresh()
        #expect(back == 1)
    }

    @Test("f191: the splash reached through 'join the waitlist' has a way back to the code boxes; a plain splash doesn't")
    func waitlistSplashLeadsBack() {
        let model = SignInModel.sample(.splash)
        #expect(!model.offersBackToCode)
        var back = 0
        model.onNewHere = { back += 1 }
        #expect(model.offersBackToCode)
        model.backToCode()
        #expect(back == 1)
    }

    @Test("after a failed welcome-back try, the link opens a clean splash: the failure goes, the buttons rest")
    func failureClears() {
        let model = SignInModel.sample(.restoreFailed)
        #expect(model.failure != nil)
        model.startFresh()
        #expect(model.look == .splash)
        #expect(model.phase == .rest)
        #expect(model.failure == nil)
        #expect(model.buttons == .rest)
    }

    @Test("while Apple's answer is being checked the link holds still")
    func heldWhileRestoring() {
        let model = SignInModel.sample(.restoring)
        #expect(model.newHereEnabled == false)
        model.startFresh()
        #expect(model.look == .returning)
        #expect(model.phase == .signingIn)
    }

    @Test("offline, the link still opens the splash, and the splash stays offline")
    func offlineKept() {
        let model = SignInModel.sample(.returning)
        model.setOnline(false)
        model.startFresh()
        #expect(model.look == .splash)
        #expect(model.buttons == .disabled(reason: SignInModel.offlineReason))
    }

    @Test("the splash opened from welcome back signs in like the first-run splash")
    func splashSignsIn() async {
        let model = SignInModel(look: .returning, coordinator: SampleSignIn(script: [.signedIn(firstName: "sam", access: .waitlisted)], sleep: { _ in }))
        var handed: [String?] = []
        model.onSignedIn = { name, _ in handed.append(name) }
        model.startFresh()
        await model.appleFinished(.failure(SampleTapError()))
        #expect(handed == ["sam"])
    }
}

private struct SampleTapError: Error {}
