import AuthenticationServices
@testable import Retrospect
import Testing

private struct AppleStub: Error {}

/// Change 39 (F149, F178): the invite code is the first screen. Signed out with no code, the gate is the ticket with
/// empty tiles; a code the public door says is live becomes the promise with Sign in with Apple; nothing here lets
/// anyone past the gate (that is still the signed-in check and the tear).
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct InviteFirstTests {
    private static let quickly: @Sendable (Duration) async -> Void = { _ in }

    private func gate(_ source: ScriptedInviteSource, signedOut: Bool = true) -> InviteModel {
        InviteModel(phase: .typed, source: source, signIn: source, signedOut: signedOut, sleep: Self.quickly)
    }

    private func typeWholeCode(_ model: InviteModel) async {
        model.setCode(SampleInvite.code)
        await model.submitTyped()
    }

    // MARK: The typed code, signed out

    @Test("a live code becomes the promise: who kept the place, and Sign in with Apple; nothing printed, nothing torn")
    func liveCodeIsThePromise() async {
        let source = ScriptedInviteSource()
        source.typed = .promised(SampleInvite.face)
        let model = gate(source)
        await typeWholeCode(model)
        #expect(source.typedCodes == [SampleInvite.code])
        #expect(model.phase == .promise)
        #expect(model.promiseTitle == "priya kept a place for you.")
        #expect(model.promiseLine == "sign in and your ticket prints.")
        #expect(model.notice == nil)
        #expect(model.confirms == 1)
        #expect(model.signedOut)
        #expect(source.tearCalls == 0)
    }

    @Test("a live code with no name (a founder invite) is the neutral promise")
    func liveCodeNoName() async {
        let source = ScriptedInviteSource()
        source.typed = .promised(nil)
        let model = gate(source)
        await typeWholeCode(model)
        #expect(model.phase == .promise)
        #expect(model.promiseTitle == "a place, kept for you.")
    }

    @Test("f190: a code the preview won't confirm is unconfirmed, not wrong: tiles kept, no shake, sign in to check it")
    func notLive() async {
        let source = ScriptedInviteSource()
        source.typed = .refused(nil, .invalid)
        let model = gate(source)
        var doors: [FirstRunRoute.Door] = []
        model.onSignIn = { doors.append($0) }
        await typeWholeCode(model)
        #expect(model.phase == .typed)
        #expect(model.caption == "we couldn't check that code yet. sign in to check it.")
        #expect(model.wrongCodes == 0, "never the shake")
        #expect(model.unconfirmedCodes == 1)
        #expect(model.tiles == SampleInvite.code, "the tiles stay")
        #expect(model.offersCheckBySignIn)
        #expect(!model.offersMemberSignIn, "one way to sign in at a time")
        await model.checkBySignIn()
        #expect(source.keptForSignIn == [SampleInvite.code], "kept as the pending code for the signed-in check")
        #expect(doors.isEmpty, "never 'welcome back': the page becomes the first-time sign-in")
        #expect(model.phase == .promise)
    }

    @Test("f190: signed in, a refused code is still the wrong-code words; 'sign in to check it' is only for signed out")
    func signedInStillWrong() async {
        let source = ScriptedInviteSource()
        source.typed = .refused(nil, .invalid)
        let model = gate(source, signedOut: false)
        await typeWholeCode(model)
        #expect(model.caption == "that code didn't work. check it, or ask for a new one.")
        #expect(!model.offersCheckBySignIn)
    }

    @Test("f216: signed out with short codes minted, a quiet 8 the preview won't confirm is unconfirmed too")
    func quietEightUnconfirmed() async {
        let source = ScriptedInviteSource()
        source.typed = .refused(nil, .invalid)
        let model = gate(source)
        model.shortCodesMinted = true
        model.setCode(String(SampleInvite.code.prefix(8)))
        for _ in 0 ..< 200 where source.typedCodes.isEmpty || model.notice == nil {
            await Task.yield()
        }
        #expect(source.typedCodes == [String(SampleInvite.code.prefix(8))])
        #expect(model.caption == "we couldn't check that code yet. sign in to check it.")
        #expect(model.offersCheckBySignIn)
        #expect(model.tiles.count == 8, "the tiles stay")
    }

    @Test("second review, finding 8: a tear refused for too many tries says the real wait")
    func tearRateLimited() async {
        let source = ScriptedInviteSource()
        source.tears = [.rateLimited(retryAfterSeconds: 3 * 3600)]
        let model = InviteModel(phase: .ready, source: source, signIn: source, face: SampleInvite.face, firstName: "sam", sleep: Self.quickly)
        await model.commitTear()
        #expect(model.caption == "too many tries. try again in 3 hours.")
    }

    @Test("f192, founder 7 Dec: signed in or out, the stub's line never mentions a link")
    func pillWithoutALink() {
        #expect(gate(ScriptedInviteSource()).stubInstruction()?.words == "type your code here")
        #expect(gate(ScriptedInviteSource(), signedOut: false).stubInstruction()?.words == "type your code here")
    }

    @Test("F240: the lockout says the real remaining wait", arguments: [
        (30, "a minute"), (60, "a minute"), (61, "2 minutes"), (720, "12 minutes"), (3600, "an hour"), (3601, "2 hours"), (10800, "3 hours"),
        (86400, "24 hours"),
    ])
    func waitWords(_ seconds: Int, _ words: String) {
        #expect(InviteModel.wait(seconds: seconds) == words)
    }

    @Test("review finding 4: until short codes are minted, a pause after 8 characters sends nothing")
    func noQuietCheckBeforeMinting() async {
        let source = ScriptedInviteSource()
        let model = gate(source)
        #expect(!model.shortCodesMinted)
        // typed key by key (a whole 8 in one edit is a paste, which is checked at once by design)
        var typed = ""
        for character in SampleInvite.code.prefix(8) {
            typed.append(character)
            model.setCode(typed)
        }
        for _ in 0 ..< 50 {
            await Task.yield()
        }
        #expect(source.typedCodes.isEmpty)
    }

    @Test("offline, too many tries, or a failure: the existing words for each, the tiles kept", arguments: [
        (Session.Wait.offline, "no connection. nothing was used; try again."),
        (.rateLimited(retryAfterSeconds: 30), "too many tries. try again in a minute."),
        (.failed, "that didn't go through. try again."),
    ])
    func waits(_ wait: Session.Wait, _ words: String) async {
        let source = ScriptedInviteSource()
        source.typed = .waiting(wait)
        // "Too many tries" locks the field for the server's wait, and its words go when the lock lifts. That wait runs
        // on a clock only the test moves: with an instant wait the lock's task could lift it (and clear the words)
        // before the checks below, which is how the caption once read nil on a busy GitHub runner (16 Nov).
        let clock = TestClock()
        let model = InviteModel(phase: .typed, source: source, signIn: source, signedOut: true, sleep: InviteModelTests.on(clock))
        await typeWholeCode(model)
        #expect(model.phase == .typed)
        #expect(model.caption == words)
        #expect(model.tiles == SampleInvite.code)
        guard case let .rateLimited(seconds) = wait else {
            #expect(!model.codeLocked)
            return
        }
        // the lock holds for exactly the server's wait, then the field opens and the words go
        #expect(model.codeLocked)
        clock.advance(by: .seconds(seconds ?? 60))
        await observedUntil { !model.codeLocked }
        #expect(model.notice == nil)
        #expect(model.tiles == SampleInvite.code)
    }

    @Test("offline, the code is asked again when the connection returns, and then answered")
    func offlineThenBack() async {
        let source = ScriptedInviteSource()
        source.typed = .waiting(.offline)
        let model = gate(source)
        await typeWholeCode(model)
        source.typed = .promised(SampleInvite.face)
        await model.connection(true)
        #expect(source.typedCodes.count == 2)
        #expect(model.phase == .promise)
    }

    @Test("after the promise, signing in checks the kept code and prints, exactly as a link does; the model is signed in from then on")
    func promiseThenSignIn() async {
        let source = ScriptedInviteSource()
        source.typed = .promised(SampleInvite.face)
        let model = gate(source)
        await typeWholeCode(model)
        await model.appleFinished(.failure(AppleStub()))
        #expect(model.phase == .printing)
        #expect(model.printedCode == SampleInvite.code)
        #expect(!model.signedOut)
        #expect(!model.offersMemberSignIn)
    }

    // MARK: Nothing gets past the gate signed out

    @Test("signed out, no answer to a typed code reaches a ticket that can be torn, 'you're in', or the hand-off", arguments: [
        Session.Ticket.none, .promised(SampleInvite.face), .printing(SampleInvite.face), .youreIn(SampleInvite.youreIn),
        .refused(SampleInvite.face, .used), .refused(nil, .invalid), .waiting(.offline),
    ])
    func neverPastTheGate(_ answer: Session.Ticket) async {
        let source = ScriptedInviteSource()
        source.typed = answer
        let model = gate(source)
        var finished = 0
        model.onFinish = { finished += 1 }
        await typeWholeCode(model)
        await model.commitTear()
        model.begin()
        #expect(model.phase == .typed || model.phase == .promise, "\(answer) → \(model.phase)")
        #expect(model.signedOut)
        #expect(finished == 0)
        #expect(source.tearCalls == 0)
        #expect(source.begun == 0)
    }

    // MARK: The link and the waitlist (F178)

    @Test("'already a member? sign in' is offered on the signed-out ticket only: not signed in, not on the promise")
    func memberLinkWhere() {
        #expect(InviteModel.memberAction == "already a member? sign in")
        #expect(gate(ScriptedInviteSource()).offersMemberSignIn)
        #expect(!gate(ScriptedInviteSource(), signedOut: false).offersMemberSignIn)
        let source = ScriptedInviteSource()
        let promise = InviteModel(phase: .promise, source: source, signIn: source, signedOut: true, sleep: Self.quickly)
        #expect(!promise.offersMemberSignIn)
    }

    @Test("the link hands to the member door; signed in it does nothing")
    func memberLinkHandsOn() {
        var asked: [FirstRunRoute.Door] = []
        let model = gate(ScriptedInviteSource())
        model.onSignIn = { asked.append($0) }
        model.memberSignIn()
        #expect(asked == [.member])
        let inside = gate(ScriptedInviteSource(), signedOut: false)
        inside.onSignIn = { asked.append($0) }
        inside.memberSignIn()
        #expect(asked == [.member])
    }

    @Test("the waitlist stays offered signed out; it needs an account, so the button hands to sign-in and opens no sheet")
    func waitlistSignedOut() {
        var asked: [FirstRunRoute.Door] = []
        let model = gate(ScriptedInviteSource())
        model.onSignIn = { asked.append($0) }
        #expect(model.waitlistPlace == .foot)
        model.openWaitlist()
        #expect(asked == [.waitlist])
        #expect(model.waitlist == .closed)
    }

    @Test("signed in, the waitlist button opens the sheet as before and asks for no sign-in")
    func waitlistSignedIn() {
        var asked: [FirstRunRoute.Door] = []
        let model = gate(ScriptedInviteSource(), signedOut: false)
        model.onSignIn = { asked.append($0) }
        model.openWaitlist()
        #expect(asked.isEmpty)
        #expect(model.waitlist == .sheet)
    }

    // MARK: A link arrives while the ticket is up

    @Test("a link that arrives while the signed-out ticket is up moves it to the promise; signed in, or past typing, nothing moves")
    func linkArrives() {
        let model = gate(ScriptedInviteSource())
        model.linkArrived(SampleInvite.face)
        #expect(model.phase == .promise)
        #expect(model.promiseTitle == "priya kept a place for you.")

        let neutral = gate(ScriptedInviteSource())
        neutral.linkArrived(nil)
        #expect(neutral.phase == .promise)
        #expect(neutral.promiseTitle == "a place, kept for you.")

        let inside = gate(ScriptedInviteSource(), signedOut: false)
        inside.linkArrived(SampleInvite.face)
        #expect(inside.phase == .typed)
    }

    // MARK: Where the live page opens

    @Test("the live gate opens on the signed-out ticket only when nobody is signed in and no code waits")
    func whereTheGateOpens() {
        #expect(InviteGateHost.phase(signedIn: false, hasCode: false) == .typed, "change 39: the code first")
        #expect(InviteGateHost.phase(signedIn: false, hasCode: true) == .promise, "a link's code: the promise, as before")
        #expect(InviteGateHost.phase(signedIn: false, hasCode: nil) == .promise, "an unread Keychain never shows empty tiles")
        #expect(InviteGateHost.phase(signedIn: true, hasCode: false) == .typed)
        #expect(InviteGateHost.phase(signedIn: true, hasCode: true) == .typed, "signed in, the waiting code is checked from the typed ticket, as before")
    }

    // MARK: Sample states

    #if DEBUG
    @Test("the launcher's signed-out states are the typed ticket, signed out, with the link")
    func sampleStates() {
        for scenario in [InviteScenario.typedSignedOut, .typedSignedOutUnconfirmed, .typedSignedOutOffline, .typedSignedOutPlay] {
            let model = InviteModel.sample(scenario)
            #expect(model.phase == .typed)
            #expect(model.signedOut)
            // "already a member? sign in" steps aside while "sign in to check it" shows (second review, finding 9)
            #expect(model.offersMemberSignIn == (scenario != .typedSignedOutUnconfirmed))
            #expect(InviteScenario.pi1.contains(scenario))
        }
        #expect(!InviteModel.sample(.typed).signedOut, "the signed-in typed ticket is unchanged")
    }

    @Test("the sample source answers a signed-out typed code with the promise, never a printed ticket")
    func sampleSourceSignedOut() async {
        var script = SampleInviteSource.Script()
        script.signedOut = true
        let source = SampleInviteSource(script: script, sleep: Self.quickly)
        #expect(await source.type(code: SampleInvite.code) == .promised(SampleInvite.face))
        #expect(await source.type(code: "0000000000000") == .refused(nil, .invalid))
    }
    #endif
}
