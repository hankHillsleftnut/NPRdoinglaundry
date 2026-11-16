import AuthenticationServices
@testable import Retrospect
import Testing

/// A source whose every answer the test chooses, and whose calls it counts.
@MainActor
final class ScriptedInviteSource: InviteSource, SignInCoordinating {
    var signIn: SignInResult = .signedIn(firstName: "sam", access: .waitlisted)
    var afterSignIn: Session.Ticket = .printing(SampleInvite.face)
    var typed: Session.Ticket = .printing(SampleInvite.face)
    var tears: [Session.TearOutcome] = [.yours(SampleInvite.youreIn)]
    /// When set, the server's answer to the tear waits until this clock reaches one second. The instant is absolute,
    /// so it doesn't matter whether the test moves the clock before or after the tear starts.
    var tearClock: TestClock?
    var joins = true
    private(set) var tearCalls = 0
    private(set) var tearTouchDowns = 0
    private(set) var begun = 0
    private(set) var typedCodes: [String] = []
    private(set) var keptForSignIn: [String] = []

    func prepare(_: ASAuthorizationAppleIDRequest) {}
    func complete(_: Result<ASAuthorization, any Error>) async -> SignInResult { signIn }
    func ticketAfterSignIn() async -> Session.Ticket { afterSignIn }
    func type(code: String) async -> Session.Ticket {
        typedCodes.append(code)
        return typed
    }

    func beginTear() { tearTouchDowns += 1 }
    func tear() async -> Session.TearOutcome {
        tearCalls += 1
        if let tearClock {
            try? await tearClock.sleep(until: ScriptedInviteSource.tearAnswers)
        }
        return tears.isEmpty ? .failed : tears.removeFirst()
    }

    func pendingCode() async -> String? { SampleInvite.code }
    func keepForSignIn(code: String) async { keptForSignIn.append(code) }
    func joinWaitlist(reason _: String?) async -> Bool { joins }
    func begin() { begun += 1 }

    /// When the held tear answers: `tearClock.advance(by: .seconds(1))` lets it through.
    static let tearAnswers = TestClock.Instant(offset: .seconds(1))
}

private struct AppleStub: Error {}

@MainActor
final class ModelBox {
    var model: InviteModel?
}

/// No test here waits on the wall clock: the model's waits and the server's answers run on clocks the test moves,
/// and a test waits for a state by observing it. A wait that never ends fails at the time limit.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct InviteModelTests {
    private func model(_ phase: InviteModel.Phase, _ source: ScriptedInviteSource, name: String? = "sam") -> InviteModel {
        InviteModel(
            phase: phase, source: source, signIn: source, preview: SampleInvite.face, face: SampleInvite.face, firstName: name,
            sleep: Self.quickly
        )
    }

    /// Every wait is instant except the tear's eight-second limit, which never fires here.
    static let quickly: @Sendable (Duration) async -> Void = { duration in
        if duration == .seconds(8) {
            try? await Task.sleep(for: .seconds(3600))
        }
    }

    /// Every wait of the model runs on `clock`, which only the test moves: a wait of `d` ends once the clock
    /// reaches `d` from zero, whether the test moves it before or after the wait starts.
    static func on(_ clock: TestClock) -> @Sendable (Duration) async -> Void {
        { duration in try? await clock.sleep(until: TestClock.Instant(offset: duration)) }
    }

    // MARK: Sign in

    @Test("sign-in then a usable check prints the ticket with the inviter's face")
    func signInPrints() async {
        let source = ScriptedInviteSource()
        let model = model(.promise, source)
        await model.appleFinished(.failure(AppleStub()))
        #expect(model.phase == .printing)
        #expect(model.face == SampleInvite.face)
        #expect(model.printAnimates)
        #expect(model.printedCode == SampleInvite.code)
    }

    @Test("a cancelled Apple sheet changes nothing and says nothing")
    func cancelled() async {
        let source = ScriptedInviteSource()
        source.signIn = .cancelled
        let model = model(.promise, source)
        await model.appleFinished(.failure(AppleStub()))
        #expect(model.phase == .promise)
        #expect(model.notice == nil)
        #expect(model.warnings == 0)
    }

    @Test("a failed sign-in says so, warns once, and offers the button again")
    func signInFailed() async {
        let source = ScriptedInviteSource()
        source.signIn = .failed
        let model = model(.promise, source)
        await model.appleFinished(.failure(AppleStub()))
        #expect(model.phase == .promise)
        #expect(model.notice == .signInFailed)
        #expect(model.promiseLine == "that didn't work. nothing is lost; try again.")
        #expect(model.warnings == 1)
    }

    @Test("the inviter's name shows only when the preview said it")
    func neutralPromise() {
        let neutral = InviteModel(phase: .promise, source: ScriptedInviteSource(), signIn: ScriptedInviteSource(), preview: nil)
        #expect(neutral.promiseTitle == "a place, kept for you.")
        #expect(neutral.promiseLabel == nil)
        let named = model(.promise, ScriptedInviteSource())
        #expect(named.promiseTitle == "priya kept a place for you.")
    }

    @Test("a suspended account sees only the pause")
    func suspended() async {
        let source = ScriptedInviteSource()
        source.signIn = .signedIn(firstName: "sam", access: .suspended)
        let model = model(.promise, source)
        await model.appleFinished(.failure(AppleStub()))
        #expect(model.phase == .suspended)
    }

    @Test("signed in with no code lands on the typed ticket; a member is already in")
    func noCode() async {
        let source = ScriptedInviteSource()
        source.afterSignIn = .none
        let waitlisted = model(.promise, source)
        await waitlisted.appleFinished(.failure(AppleStub()))
        #expect(waitlisted.phase == .typed)
        source.signIn = .signedIn(firstName: nil, access: .member)
        let member = model(.promise, source)
        await member.appleFinished(.failure(AppleStub()))
        #expect(member.phase == .alreadyIn)
    }

    @Test("a check that can't finish waits, and a retry prints")
    func waitsThenPrints() async {
        let source = ScriptedInviteSource()
        source.afterSignIn = .waiting(.offline)
        let model = model(.promise, source)
        await model.appleFinished(.failure(AppleStub()))
        #expect(model.phase == .waiting(.offline))
        #expect(model.promiseLine == "waiting for a connection")
        source.afterSignIn = .printing(SampleInvite.face)
        await model.retry()
        #expect(model.phase == .printing)
    }

    // MARK: Typing

    @Test("the 13th character checks the code once; a usable one is ready with no print")
    func typedUsable() async {
        let source = ScriptedInviteSource()
        let model = model(.typed, source)
        model.setCode("7kq2-m9xd-4rta")
        #expect(source.typedCodes.isEmpty)
        model.setCode("7kq2-m9xd-4rta-b")
        await model.submitTyped()
        #expect(model.phase == .ready)
        #expect(!model.printAnimates)
        #expect(model.tiles == SampleInvite.code)
    }

    @Test("a wrong code shakes, clears the tiles right to left and says so")
    func typedWrong() async {
        let source = ScriptedInviteSource()
        source.typed = .refused(nil, .invalid)
        let model = model(.typed, source)
        model.setCode(SampleInvite.code)
        await model.submitTyped()
        #expect(model.phase == .typed)
        #expect(model.wrongCodes == 1)
        #expect(model.tiles.isEmpty)
        #expect(model.caption == "that code didn't work. check it, or ask for a new one.")
    }

    @Test("typing again after a wrong code clears the words")
    func typingClearsNotice() async {
        let source = ScriptedInviteSource()
        source.typed = .refused(nil, .invalid)
        let model = model(.typed, source)
        model.setCode(SampleInvite.code)
        await model.submitTyped()
        model.setCode("7")
        #expect(model.notice == nil)
    }

    @Test("a used code prints with 'already used', no tear, and offers the waitlist")
    func typedUsed() async {
        let source = ScriptedInviteSource()
        source.typed = .refused(SampleInvite.face, .used)
        let model = model(.typed, source)
        model.setCode(SampleInvite.code)
        await model.submitTyped()
        #expect(model.phase == .refused(.used))
        #expect(model.stubLabel == .used)
        #expect(model.offersWaitlist)
        await model.commitTear()
        #expect(source.tearCalls == 0)
    }

    @Test("rate limited: the field locks and the words say when to try again")
    func rateLimited() async {
        let source = ScriptedInviteSource()
        source.typed = .waiting(.rateLimited(retryAfterSeconds: 60))
        // The lock's minute runs on a clock only the test moves, so it can't lift before the checks below
        // (an instant wait let it lift first on a busy runner).
        let clock = TestClock()
        let model = InviteModel(
            phase: .typed, source: source, signIn: source, preview: SampleInvite.face, face: SampleInvite.face, firstName: "sam",
            sleep: Self.on(clock)
        )
        model.setCode(SampleInvite.code)
        await model.submitTyped()
        #expect(model.codeLocked)
        #expect(model.caption == "too many tries. try again in a minute.")
        model.setCode("")
        #expect(model.tiles == SampleInvite.code)
        // the minute passes: the field opens again and the words go
        clock.advance(by: .seconds(60))
        await observedUntil { !model.codeLocked }
        #expect(model.notice == nil)
    }

    // MARK: The tear

    @Test("nothing is yours until the server says so: sealing is not torn")
    func sealingIsNotTorn() async {
        let source = ScriptedInviteSource()
        let server = TestClock()
        source.tearClock = server
        let model = model(.ready, source)
        let tearing = Task { await model.commitTear() }
        await observedUntil { model.phase == .sealing }
        #expect(model.rips == 0)
        server.advance(by: .seconds(1))
        await tearing.value
        #expect(model.phase == .youreIn)
        #expect(model.rips == 1)
        #expect(model.reveals == 1)
        #expect(model.beginVisible)
    }

    @Test("offline at the tear springs back whole, keeps the code and says nothing was used")
    func tearOffline() async {
        let source = ScriptedInviteSource()
        source.tears = [.offline, .yours(SampleInvite.youreIn)]
        let model = model(.ready, source)
        await model.commitTear()
        #expect(model.phase == .ready)
        #expect(model.caption == "waiting for a connection. nothing was used.")
        #expect(model.warnings == 1)
        // the next try is the same ticket, and it goes through
        await model.commitTear()
        #expect(source.tearCalls == 2)
        #expect(model.phase == .youreIn)
    }

    @Test("someone else used it meanwhile: the ticket is refused with the waitlist")
    func tearUsed() async {
        let source = ScriptedInviteSource()
        source.tears = [.used]
        let model = model(.ready, source)
        await model.commitTear()
        #expect(model.phase == .refused(.used))
        #expect(model.caption == "someone else used this one just now.")
        #expect(model.offersWaitlist)
    }

    @Test("any other failure keeps the ticket and says it didn't go through")
    func tearFailed() async {
        let source = ScriptedInviteSource()
        source.tears = [.failed]
        let model = model(.ready, source)
        await model.commitTear()
        #expect(model.phase == .ready)
        #expect(model.caption == "that didn't go through. nothing was used; try again.")
    }

    @Test("a second tear while one is sealing does nothing")
    func singleTear() async {
        let source = ScriptedInviteSource()
        let server = TestClock()
        source.tearClock = server
        let model = model(.ready, source)
        let first = Task { await model.commitTear() }
        await observedUntil { model.phase == .sealing }
        await model.commitTear()
        server.advance(by: .seconds(1))
        await first.value
        #expect(source.tearCalls == 1)
    }

    @Test("editing the field while a wrong code clears neither crashes nor eats typed characters")
    func editWhileClearing() async {
        let source = ScriptedInviteSource()
        source.typed = .refused(nil, .invalid)
        let box = ModelBox()
        let model = InviteModel(
            phase: .typed, source: source, signIn: source, preview: SampleInvite.face, face: SampleInvite.face, firstName: "sam",
            sleep: { _ in
                await MainActor.run {
                    box.model?.setCode("")
                    box.model?.setCode("A")
                }
            }
        )
        box.model = model
        model.setCode(SampleInvite.code)
        await model.submitTyped()
        #expect(model.tiles.isEmpty)
        #expect(model.phase == .typed)
    }

    @Test("a tear over eight seconds springs back, and a late success still lets the person in")
    func timeout() async {
        let source = ScriptedInviteSource()
        let server = TestClock()
        source.tearClock = server
        // the model's waits are instant, so the eight seconds pass while the server's answer is still held
        let model = InviteModel(
            phase: .ready, source: source, signIn: source, preview: SampleInvite.face, face: SampleInvite.face, firstName: "sam",
            sleep: { _ in }
        )
        await model.commitTear()
        #expect(model.phase == .ready)
        #expect(model.caption == "that didn't go through. nothing was used; try again.")
        // the late answer lands: the person is let in
        server.advance(by: .seconds(1))
        await observedUntil { model.phase == .youreIn }
        #expect(source.tearCalls == 1)
    }

    @Test("begin hands on once, and only after the words have landed")
    func begin() async {
        let source = ScriptedInviteSource()
        let model = model(.ready, source)
        var finished = 0
        model.onFinish = { finished += 1 }
        model.begin()
        #expect(source.begun == 0)
        await model.commitTear()
        model.begin()
        #expect(source.begun == 1)
        #expect(finished == 1)
    }

    @Test("the tear key is made at touch-down, only while the ticket is ready")
    func touchDown() {
        let source = ScriptedInviteSource()
        let ready = model(.ready, source)
        ready.tearTouchedDown()
        #expect(source.tearTouchDowns == 1)
        model(.typed, source).tearTouchedDown()
        #expect(source.tearTouchDowns == 1)
    }

    // MARK: Words and relaunch

    @Test("you're in reads with the name, the inviter, and neutral without them")
    func words() {
        let source = ScriptedInviteSource()
        #expect(model(.youreIn, source).youreInTitle == "you're in, sam.")
        #expect(model(.youreIn, source, name: nil).youreInTitle == "you're in.")
        let anonymous = InviteModel(phase: .youreIn, source: source, signIn: source, firstName: "sam")
        #expect(anonymous.youreInLine == "someone kept this for you. make it count.")
    }

    @Test("a relaunch lands on the ticket whole before the tear, and on you're in after it")
    func relaunch() {
        #expect(InviteModel.relaunched(.promise) == .promise)
        for phase in [InviteModel.Phase.printing, .ready, .sealing] {
            #expect(InviteModel.relaunched(phase) == .ready)
        }
        #expect(InviteModel.relaunched(.torn) == .youreIn)
        #expect(InviteModel.relaunched(.youreIn) == .youreIn)
    }

    // MARK: The waitlist

    @Test("joined shows only after the door said so; a failure keeps the sheet")
    func waitlist() async {
        let source = ScriptedInviteSource()
        source.joins = false
        let model = model(.typed, source)
        model.openWaitlist()
        await model.join(reason: "  ")
        #expect(model.waitlist == .failed)
        source.joins = true
        await model.join(reason: nil)
        #expect(model.waitlist == .joined)
        #expect(model.caption == "you're on the list.")
        model.closeWaitlist()
        #expect(model.waitlist == .joined)
    }

    // MARK: Connection and limits

    @Test("a typed code that couldn't be checked offline is sent again, once, when the connection returns")
    func typedOfflineRetries() async {
        let source = ScriptedInviteSource()
        source.typed = .waiting(.offline)
        let model = model(.typed, source)
        model.setCode(SampleInvite.code)
        await model.submitTyped()
        #expect(model.notice == .typeOffline)
        #expect(model.tiles == SampleInvite.code)
        source.typed = .printing(SampleInvite.face)
        await model.connection(true)
        #expect(source.typedCodes.count == 2)
        #expect(model.phase == .ready)
        await model.connection(true)
        #expect(source.typedCodes.count == 2)
    }

    @Test("a waiting link check runs again when the connection returns, and offline rests the buttons")
    func linkRetriesOnConnection() async {
        let source = ScriptedInviteSource()
        source.afterSignIn = .waiting(.offline)
        let model = model(.promise, source)
        await model.appleFinished(.failure(AppleStub()))
        await model.connection(false)
        #expect(!model.isOnline)
        source.afterSignIn = .printing(SampleInvite.face)
        await model.connection(true)
        #expect(model.phase == .printing)
    }

    @Test("the preview shows only while signed out and never after sign-in")
    func previewGoesAfterSignIn() async {
        let source = ScriptedInviteSource()
        let model = model(.promise, source)
        #expect(model.preview == SampleInvite.face)
        await model.appleFinished(.failure(AppleStub()))
        #expect(model.preview == nil)
        model.setPreview(SampleInvite.face)
        #expect(model.preview == nil)
        #expect(model.promiseTitle == "a place, kept for you.")
    }

    @Test("the waitlist note is held to 280 UTF-16 units without cutting a character in half")
    func noteLimit() {
        let long = String(repeating: "a", count: 300)
        #expect(InviteWaitlistSheet.clipped(long).utf16.count == 280)
        let emoji = String(repeating: "a", count: 279) + "🙂"
        let clipped = InviteWaitlistSheet.clipped(emoji)
        #expect(clipped.utf16.count == 279)
        #expect(!clipped.contains("🙂"))
    }

    // MARK: Scenarios

    @Test("every scenario builds without a network, and every launcher state is a scenario")
    func scenarios() {
        for scenario in InviteScenario.allCases {
            _ = InviteModel.sample(scenario)
        }
        #expect(Set(InviteScenario.pi1 + InviteScenario.pi2) == Set(InviteScenario.allCases))
    }

    @Test("the sample code is usable and any other is not")
    func sampleSource() async {
        let source = SampleInviteSource(sleep: { _ in })
        #expect(await source.type(code: "7kq2-m9xd-4rta-b") == .printing(SampleInvite.face))
        #expect(await source.type(code: "AAAAAAAAAAAAA") == .refused(nil, .invalid))
    }
}
