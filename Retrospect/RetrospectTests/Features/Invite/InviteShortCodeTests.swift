import AuthenticationServices
import Foundation
import Observation
@testable import Retrospect
import Testing

/// A source that holds every typed check until the test answers it, and counts them (observable, so a test can
/// wait for a check to start without a clock).
@MainActor @Observable
final class HeldInviteSource: InviteSource, SignInCoordinating {
    private(set) var typedCodes: [String] = []
    @ObservationIgnored private var waiting: [CheckedContinuation<Session.Ticket, Never>] = []

    func prepare(_: ASAuthorizationAppleIDRequest) {}
    func complete(_: Result<ASAuthorization, any Error>) async -> SignInResult { .cancelled }
    func ticketAfterSignIn() async -> Session.Ticket { .none }
    func type(code: String) async -> Session.Ticket {
        await withCheckedContinuation { continuation in
            waiting.append(continuation)
            typedCodes.append(code)
        }
    }

    /// The server answers the oldest check still waiting.
    func answer(_ ticket: Session.Ticket) {
        waiting.removeFirst().resume(returning: ticket)
    }

    func beginTear() {}
    func tear() async -> Session.TearOutcome { .failed }
    func pendingCode() async -> String? { nil }
    func keepForSignIn(code _: String) async {}
    func joinWaitlist(reason _: String?) async -> Bool { true }
    func begin() {}
}

/// Change 51 (F156, F161): a code is 8 characters from now on, and every 13-character code made before keeps
/// working. The hard part is when to check: 8 characters may be a whole new code or the start of an old one.
/// The rule: 13 checks at once; 8 checks after a short rest with no ninth character, quietly (a "no" keeps the
/// tiles, no shake); a pasted 8 or 13 checks at once. No test waits on the wall clock.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct InviteShortCodeTests {
    static let short = "7KQ2M9XD"
    static let long = SampleInvite.code
    static let wrongWords = "that code didn't work. check it, or ask for a new one."

    /// The model's waits run on `clock`, each from the moment it starts.
    private func model(_ source: some InviteSource & SignInCoordinating, clock: TestClock) -> InviteModel {
        let made = InviteModel(
            phase: .typed, source: source, signIn: source, firstName: "sam",
            sleep: { duration in try? await clock.sleep(for: duration) }
        )
        made.shortCodesMinted = true // these tests are the 8-character path, as it will be once codes are minted
        return made
    }

    /// One key at a time, as a person types: the field grows by a character per edit.
    private func type(_ text: String, into model: InviteModel, after field: String = "") {
        var held = field
        for character in text {
            held.append(character)
            model.setCode(held)
        }
    }

    /// Time passes once the model is waiting on it (a wait that has not begun would miss the clock's move).
    private func pass(_ duration: Duration, on clock: TestClock) async {
        while clock.pendingSleeps == 0, !Task.isCancelled {
            await Task.yield()
        }
        clock.advance(by: duration)
    }

    /// Lets every task already able to run, run. Only for "nothing happened" checks.
    private func drain() async {
        for _ in 0 ..< 200 {
            await Task.yield()
        }
    }

    // MARK: What a code is

    @Test("8 characters are a code, read like any other", arguments: [
        ("7KQ2M9XD", "7KQ2M9XD"), ("7kq2-m9xd", "7KQ2M9XD"), (" 7kq2 m9xd ", "7KQ2M9XD"), ("oil0-1l1o", "01101110"),
    ])
    func eightIsACode(raw: String, expected: String) {
        #expect(Session.InviteCode.normalise(raw) == expected)
    }

    @Test("every 13-character code still is one")
    func thirteenStillIs() {
        #expect(Session.InviteCode.normalise("7kq2-m9xd-4rta-b") == Self.long)
        #expect(Session.InviteCode.normalise("0IL0-1l1o-OOOO-1") == "0110111000001")
    }

    @Test("no other length is a code", arguments: ["", "7", "7KQ2M9X", "7KQ2M9XD4", "7KQ2M9XD4RTA", "7KQ2M9XD4RTABB", "7KQ2M9XU"])
    func otherLengths(raw: String) {
        #expect(Session.InviteCode.normalise(raw) == nil)
    }

    @Test("an invite link carries an 8-character code, or a 13-character one")
    func links() throws {
        let base = try #require(URL(string: "https://retrospect-api.onrender.com"))
        func parse(_ text: String) throws -> Routing.Destination? {
            try Routing.Parser.parse(#require(URL(string: text)), inviteBase: base)
        }
        #expect(try parse("https://retrospect-api.onrender.com/i/7KQ2M9XD") == .invite(code: "7KQ2M9XD"))
        #expect(try parse("https://retrospect-api.onrender.com/i/7kq2-m9xd") == .invite(code: "7KQ2M9XD"))
        #expect(try parse("https://retrospect-api.onrender.com/i/7KQ2M9XD4RTAB") == .invite(code: Self.long))
        #expect(try parse("https://retrospect-api.onrender.com/i/7KQ2M9XD4") == nil)
        #expect(try parse("https://retrospect-api.onrender.com/i/7KQ2M9XD4RTA") == nil)
    }

    // MARK: When the check runs

    @Test("8 typed characters check after a short rest, and a usable code is ready")
    func eightChecksAfterARest() async {
        let source = ScriptedInviteSource()
        let clock = TestClock()
        let model = model(source, clock: clock)
        type(Self.short, into: model)
        await drain()
        #expect(source.typedCodes.isEmpty, "not on the 8th key: a ninth may be coming")
        await pass(.seconds(5), on: clock)
        await observedUntil { model.phase == .ready }
        #expect(source.typedCodes == [Self.short])
        #expect(model.tiles == Self.short)
    }

    @Test("typing straight through to 13 checks once, the 13, and never the first 8")
    func thirteenTypedThrough() async {
        let source = ScriptedInviteSource()
        let clock = TestClock()
        let model = model(source, clock: clock)
        type(Self.long, into: model)
        await observedUntil { model.phase == .ready }
        await drain()
        clock.advance(by: .seconds(5))
        await drain()
        #expect(source.typedCodes == [Self.long])
    }

    @Test("an 8 the server refuses stays on the tiles: no shake, no clearing, and a ninth character carries on")
    func refusedEightIsQuiet() async {
        let source = ScriptedInviteSource()
        source.typed = .refused(nil, .invalid)
        let clock = TestClock()
        let model = model(source, clock: clock)
        type(Self.short, into: model)
        await pass(.seconds(5), on: clock)
        await observedUntil { model.notice == .wrongCode }
        #expect(model.tiles == Self.short, "it may be the start of an older code")
        #expect(model.wrongCodes == 0, "no shake")
        #expect(model.caption == Self.wrongWords)
        type("4", into: model, after: Self.short)
        #expect(model.notice == nil)
        #expect(model.tiles == Self.short + "4")
        source.typed = .printing(SampleInvite.face)
        type("RTAB", into: model, after: Self.short + "4")
        await observedUntil { model.phase == .ready }
        #expect(source.typedCodes == [Self.short, Self.long])
    }

    @Test("an answer for 8 that arrives after a ninth character is dropped; the 13 is checked after it")
    func lateAnswerForEight() async {
        let source = HeldInviteSource()
        let clock = TestClock()
        let model = model(source, clock: clock)
        type(Self.short, into: model)
        await pass(.seconds(5), on: clock)
        await observedUntil { source.typedCodes.count == 1 }
        type("4RTAB", into: model, after: Self.short)
        await drain()
        #expect(source.typedCodes == [Self.short], "one check at a time")
        source.answer(.refused(nil, .invalid))
        await observedUntil { source.typedCodes.count == 2 }
        #expect(source.typedCodes == [Self.short, Self.long])
        #expect(model.notice == nil, "the 8's 'no' is not shown over 13 characters")
        #expect(model.tiles == Self.long)
        #expect(model.wrongCodes == 0)
        source.answer(.printing(SampleInvite.face))
        await observedUntil { model.phase == .ready }
    }

    @Test("a usable answer for 8 is dropped too when the person has typed on")
    func lateYesForEight() async {
        let source = HeldInviteSource()
        let clock = TestClock()
        let model = model(source, clock: clock)
        type(Self.short, into: model)
        await pass(.seconds(5), on: clock)
        await observedUntil { source.typedCodes.count == 1 }
        type("4", into: model, after: Self.short)
        source.answer(.printing(SampleInvite.face))
        await drain()
        #expect(model.phase == .typed)
        #expect(model.tiles == Self.short + "4")
    }

    @Test("a pasted 8 checks at once; a wrong one shakes and clears like any whole wrong code")
    func pastedEight() async {
        let source = ScriptedInviteSource()
        source.typed = .refused(nil, .invalid)
        let clock = TestClock()
        let model = model(source, clock: clock)
        model.setCode("7kq2-m9xd")
        // the tiles clear 30 ms apart on the model's clock
        while !(model.wrongCodes == 1 && model.tiles.isEmpty), !Task.isCancelled {
            clock.advance(by: .milliseconds(30))
            await Task.yield()
        }
        #expect(source.typedCodes == [Self.short])
        #expect(model.caption == Self.wrongWords)
    }

    @Test("a pasted 13 checks at once, as it always did")
    func pastedThirteen() async {
        let source = ScriptedInviteSource()
        let model = model(source, clock: TestClock())
        model.setCode("7kq2-m9xd-4rta-b")
        await observedUntil { model.phase == .ready }
        #expect(source.typedCodes == [Self.long])
    }

    @Test("a wrong 13 still shakes and clears")
    func wrongThirteen() async {
        let source = ScriptedInviteSource()
        source.typed = .refused(nil, .invalid)
        let clock = TestClock()
        let model = model(source, clock: clock)
        type(Self.long, into: model)
        // the tiles clear 30 ms apart on the model's clock
        while !(model.wrongCodes == 1 && model.tiles.isEmpty), !Task.isCancelled {
            clock.advance(by: .milliseconds(30))
            await Task.yield()
        }
        #expect(model.wrongCodes == 1)
        #expect(model.tiles.isEmpty)
        await drain()
        clock.advance(by: .seconds(5))
        await drain()
        #expect(source.typedCodes == [Self.long], "passing back through 8 while clearing checks nothing")
    }

    @Test("deleting back to 8 checks those 8 after the rest; the same refused 8 is never sent twice")
    func deleteBackToEight() async {
        let source = ScriptedInviteSource()
        source.typed = .refused(nil, .invalid)
        let clock = TestClock()
        let model = model(source, clock: clock)
        type(Self.short + "4", into: model)
        await drain()
        clock.advance(by: .seconds(5))
        await drain()
        #expect(source.typedCodes.isEmpty, "9 characters are not a code")
        model.setCode(Self.short)
        await pass(.seconds(5), on: clock)
        await observedUntil { model.notice == .wrongCode }
        #expect(source.typedCodes == [Self.short])
        model.setCode(Self.short + "4")
        model.setCode(Self.short)
        await pass(.seconds(5), on: clock)
        await observedUntil { model.notice == .wrongCode }
        #expect(source.typedCodes == [Self.short], "the server already said no to these 8")
        #expect(model.tiles == Self.short)
    }

    @Test("offline at 8: the words say so, the tiles stay, and the check runs again when the connection returns")
    func offlineAtEight() async {
        let source = ScriptedInviteSource()
        source.typed = .waiting(.offline)
        let clock = TestClock()
        let model = model(source, clock: clock)
        type(Self.short, into: model)
        await pass(.seconds(5), on: clock)
        await observedUntil { model.notice == .typeOffline }
        #expect(model.tiles == Self.short)
        source.typed = .refused(nil, .invalid)
        await model.connection(true)
        #expect(source.typedCodes == [Self.short, Self.short])
        #expect(model.tiles == Self.short, "still typed, so still quiet")
        #expect(model.wrongCodes == 0)
        #expect(model.notice == .wrongCode)
    }

    @Test("fewer than 8, and 9 to 12, never check")
    func otherCountsNeverCheck() async {
        let source = ScriptedInviteSource()
        let clock = TestClock()
        let model = model(source, clock: clock)
        for count in [1, 7, 9, 12] {
            model.setCode("")
            type(String(Self.long.prefix(count)), into: model)
            await drain()
            clock.advance(by: .seconds(5))
            await drain()
        }
        #expect(source.typedCodes.isEmpty)
        #expect(model.phase == .typed)
    }
}
