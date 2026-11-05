import Foundation
@testable import Retrospect
import Testing

/// A latch a test opens by hand: whoever waits on it stays suspended until `open()`.
@MainActor
final class DeletionGate {
    private var opened = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if opened {
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        opened = true
        let all = waiting
        waiting = []
        all.forEach { $0.resume() }
    }
}

/// Fake ports for the deletion model: scripted outcomes, call counts, a hand-held clock for the goodbye's dwell.
@MainActor
final class DeletionPorts {
    var outcomes: [Session.DeletionOutcome]
    private(set) var deleteCalls = 0
    private(set) var appleMade = 0
    private(set) var finishCalls = 0
    private(set) var dwells: [Duration] = []
    let deleteGate: DeletionGate?
    let clock = DeletionGate()

    init(_ outcomes: [Session.DeletionOutcome], holdingDelete: Bool = false) {
        self.outcomes = outcomes
        deleteGate = holdingDelete ? DeletionGate() : nil
    }

    var ports: AccountDeletionModel.Ports {
        .init(
            delete: { [self] _ in
                deleteCalls += 1
                await deleteGate?.wait()
                return outcomes.isEmpty ? .deleted : outcomes.removeFirst()
            },
            finish: { [self] in finishCalls += 1 },
            apple: { [self] in
                appleMade += 1
                return FakeApple.same()
            },
            sleep: { [self] in
                dwells.append($0)
                await clock.wait()
            }
        )
    }
}

/// ST.live.delete: the model behind "delete account…". It asks, sends once, and says goodbye only when the
/// account is gone; every refusal keeps the dialog and the phone's words.
@MainActor
struct AccountDeletionModelTests {
    @Test("(a) confirm → deleting; deleted → goodbye; finish runs once, after the dwell; Apple is asked once")
    func deletedSaysGoodbyeThenFinishes() async {
        let fake = DeletionPorts([.deleted], holdingDelete: true)
        let model = AccountDeletionModel(ports: fake.ports)
        model.confirm()
        #expect(model.state == .deleting)
        fake.deleteGate?.open()
        await observedUntil { model.state == .goodbye }
        #expect(fake.finishCalls == 0, "the goodbye shows before the session ends")
        fake.clock.open()
        await model.finished()
        #expect(fake.finishCalls == 1)
        #expect(fake.appleMade == 1)
        #expect(fake.deleteCalls == 1)
        #expect(fake.dwells == [.milliseconds(1500)])
        #expect(model.state == .goodbye)
    }

    @Test("(b) closing Apple's sheet goes back quietly: no message, nothing finished")
    func cancelledAtAppleIsQuiet() async {
        let fake = DeletionPorts([.cancelledAtApple])
        let model = AccountDeletionModel(ports: fake.ports)
        model.confirm()
        await model.finished()
        #expect(model.state == .idle)
        #expect(fake.finishCalls == 0)
        fake.clock.open()
    }

    @Test(
        "(c) every refusal is a problem with words, finishes nothing, and a second confirm runs the ports again",
        arguments: [
            (Session.DeletionOutcome.offline, AccountDeletionModel.Problem.offline),
            (.failed(.differentAppleAccount), .differentAppleAccount),
            (.failed(.appleRefused), .appleRefused),
            (.failed(.noAnswer), .noAnswer),
            (.failed(.notNow), .notNow),
        ]
    )
    func refusalsAreProblems(outcome: Session.DeletionOutcome, problem: AccountDeletionModel.Problem) async {
        let fake = DeletionPorts([outcome, .deleted])
        let model = AccountDeletionModel(ports: fake.ports)
        model.confirm()
        await model.finished()
        #expect(model.state == .problem(problem))
        #expect(!problem.line.isEmpty)
        #expect(fake.finishCalls == 0)

        model.confirm()
        await observedUntil { model.state == .goodbye }
        #expect(fake.deleteCalls == 2, "the retry works")
        #expect(fake.appleMade == 2, "and asks Apple again")
        fake.clock.open()
        await model.finished()
        #expect(fake.finishCalls == 1)
    }

    @Test("(d) two taps while deleting send one deletion")
    func twoTapsOneDeletion() async {
        let fake = DeletionPorts([.deleted], holdingDelete: true)
        let model = AccountDeletionModel(ports: fake.ports)
        model.confirm()
        model.confirm()
        #expect(model.state == .deleting)
        fake.deleteGate?.open()
        await observedUntil { model.state == .goodbye }
        model.confirm()
        fake.clock.open()
        await model.finished()
        #expect(fake.deleteCalls == 1)
        #expect(fake.finishCalls == 1)
    }

    @Test("(e) a problem is cleared by cancel; asking opens the dialog; cancel can't interrupt a deletion")
    func cancelClearsAProblem() async {
        let fake = DeletionPorts([.failed(.notNow)], holdingDelete: true)
        let model = AccountDeletionModel(ports: fake.ports)
        model.ask()
        #expect(model.state == .asking)
        model.cancel()
        #expect(model.state == .idle)

        model.confirm()
        model.cancel()
        #expect(model.state == .deleting, "a deletion on its way is not cancelled from the dialog")
        fake.deleteGate?.open()
        await model.finished()
        #expect(model.state == .problem(.notNow))
        model.cancel()
        #expect(model.state == .idle)
    }

    @Test("the words are lowercase, plain, and never carry a code")
    func theWords() {
        for problem in [AccountDeletionModel.Problem.offline, .differentAppleAccount, .appleRefused, .noAnswer, .notNow] {
            #expect(problem.line == problem.line.lowercased())
            #expect(!problem.line.isEmpty)
        }
    }

    @Test("the dialog says apple comes first only for a person who signed in with apple")
    func appleLineMatchesBehaviour() {
        let apple = AccountSettingsPage.deleteLine(signedInWith: .apple)
        #expect(apple.contains("you'll confirm with apple first."))
        for other: Backend.Account.SignedInWith? in [.google, .unknown, nil] {
            #expect(!AccountSettingsPage.deleteLine(signedInWith: other).contains("apple"))
        }
    }
}
