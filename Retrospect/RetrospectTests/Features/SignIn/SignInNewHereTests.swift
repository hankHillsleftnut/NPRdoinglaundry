import AuthenticationServices
@testable import Retrospect
import Testing

/// F529: the sign-in page has no "new here? get started". Continue with Apple or Google decides new or returning.
/// What is left at the top is the way back to the invite gate ("have an invite code?"), only on a page that was
/// opened through one of the gate's doors (f191, change 39), on both looks.
@MainActor
struct SignInNewHereTests {
    @Test("F529: a phone that simply signed in before, or a first-time phone, has no link at the top on either look")
    func noLinkWithoutTheGate() {
        #expect(!SignInModel.sample(.returning).offersBackToCode)
        #expect(!SignInModel.sample(.splash).offersBackToCode)
        #expect(!SignInModel.sample(.restoreFailed).offersBackToCode)
    }

    @Test("opened through one of the gate's doors, both looks keep a way back to the code boxes (f191, change 39)")
    func gateDoorsLeadBack() {
        for scenario in [SignInScenario.splash, .returning, .restoreFailed] {
            let model = SignInModel.sample(scenario)
            var back = 0
            model.onBackToGate = { back += 1 }
            #expect(model.offersBackToCode)
            let look = model.look
            model.backToCode()
            #expect(back == 1)
            #expect(model.look == look, "the root swaps the page; this one keeps its look")
        }
    }

    @Test("while Apple's answer is being checked the way back holds still")
    func heldWhileSigningIn() {
        let model = SignInModel.sample(.restoring)
        var back = 0
        model.onBackToGate = { back += 1 }
        model.backToCode()
        #expect(back == 0)
        #expect(model.phase == .signingIn)
    }

    // MARK: The sample demo's fresh start (no control on the page: `DemoModel`, edge T16)

    @Test("after a failed welcome-back try, a fresh start opens a clean splash: the failure goes, the buttons rest")
    func failureClears() {
        let model = SignInModel.sample(.restoreFailed)
        #expect(model.failure != nil)
        model.startFresh()
        #expect(model.look == .splash)
        #expect(model.phase == .rest)
        #expect(model.failure == nil)
        #expect(model.buttons == .rest)
    }

    @Test("while Apple's answer is being checked a fresh start holds still")
    func heldWhileRestoring() {
        let model = SignInModel.sample(.restoring)
        model.startFresh()
        #expect(model.look == .returning)
        #expect(model.phase == .signingIn)
    }

    @Test("offline, a fresh start still opens the splash, and the splash stays offline")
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

/// `RAppleButton`'s runner: one request at a time, and each answer handed on once.
@MainActor
struct RAppleSignInRunnerTests {
    @Test("a second tap before Apple answers starts nothing: one request, one nonce, one sheet")
    func oneRequestAtATime() {
        var performed = 0
        var requests = 0
        let runner = RAppleSignInRunner(perform: { _ in performed += 1 })
        runner.run(onRequest: { _ in requests += 1 }, onCompletion: { _ in })
        runner.run(onRequest: { _ in requests += 1 }, onCompletion: { _ in })
        #expect(requests == 1)
        #expect(performed == 1)
        #expect(runner.isRunning)
    }

    @Test("Apple's answer is handed on once, and the button can then run again")
    func answerOnceThenAgain() {
        var requests = 0
        var answers = 0
        let runner = RAppleSignInRunner(perform: { _ in })
        let controller = ASAuthorizationController(authorizationRequests: [ASAuthorizationAppleIDProvider().createRequest()])
        runner.run(onRequest: { _ in requests += 1 }, onCompletion: { _ in answers += 1 })
        runner.authorizationController(controller: controller, didCompleteWithError: SampleTapError())
        #expect(answers == 1)
        #expect(!runner.isRunning)
        // a late second answer for the same request has nobody to go to
        runner.authorizationController(controller: controller, didCompleteWithError: SampleTapError())
        #expect(answers == 1)
        runner.run(onRequest: { _ in requests += 1 }, onCompletion: { _ in answers += 1 })
        #expect(requests == 2)
        #expect(runner.isRunning)
    }
}

private struct SampleTapError: Error {}
