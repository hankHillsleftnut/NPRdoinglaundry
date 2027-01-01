import Foundation
@testable import Retrospect
import SwiftUI
import Testing

/// A paywall the test answers by hand: `choose` waits until `answer(_:)`; the rest answer what the test set; counts calls.
@MainActor
private final class HeldPaywall: Flows.Paywall {
    private var pending: CheckedContinuation<Flows.Purchase, Never>?
    private(set) var offers = 0
    private(set) var chosen: [Flows.Plan] = []
    private(set) var confirms = 0
    private(set) var restores = 0
    var failsOffer = false
    var confirmAnswer = Flows.Purchase.pending
    var restoreAnswer = Flows.Restore.nothing

    func offer() async -> Result<Flows.Offer, Flows.Failure> {
        offers += 1
        return failsOffer ? .failure(Flows.Failure(.network)) : .success(SamplePaywall.offer)
    }

    func choose(_ plan: Flows.Plan) async -> Flows.Purchase {
        chosen.append(plan)
        return await withCheckedContinuation { pending = $0 }
    }

    func confirm() async -> Flows.Purchase {
        confirms += 1
        return confirmAnswer
    }

    func restore() async -> Flows.Restore {
        restores += 1
        return restoreAnswer
    }

    func entitlement() async -> Result<Flows.Entitlement, Flows.Failure> {
        .success(Flows.Entitlement(required: true, active: false))
    }

    func answer(_ purchase: Flows.Purchase) {
        pending?.resume(returning: purchase)
        pending = nil
    }

    var isAnswering: Bool {
        pending != nil
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PaywallModelTests {
    @MainActor
    private final class Exits {
        var all: [PaywallModel.Exit] = []
    }

    private func make(_ paywall: any Flows.Paywall) -> (PaywallModel, Exits) {
        let exits = Exits()
        let model = PaywallModel(paywall: paywall) { exits.all.append($0) }
        return (model, exits)
    }

    /// Taps `choice` and answers the store's sheet with `purchase`.
    private func buy(_ choice: PaywallModel.Choice, on model: PaywallModel, _ paywall: HeldPaywall, answering purchase: Flows.Purchase) async {
        async let done: Void = model.choose(choice)
        while !paywall.isAnswering {
            await Task.yield()
        }
        paywall.answer(purchase)
        await done
    }

    @Test("the plans load from the seam once, with Paper's prices and saving")
    func loadsOffer() async {
        let paywall = HeldPaywall()
        let (model, _) = make(paywall)
        #expect(model.phase == .loading)
        await model.load()
        await model.load()
        #expect(paywall.offers == 1)
        #expect(model.phase == .ready)
        #expect(model.offer?.monthly.displayPrice == "$24.99")
        #expect(model.offer?.yearly.displayPrice == "$239.99")
        #expect(model.offer?.saving == "save 20%")
    }

    @Test("plans that don't load are a drawn failure: try again asks the store again, and nothing can be bought meanwhile")
    func failedLoad() async {
        let paywall = HeldPaywall()
        paywall.failsOffer = true
        let (model, exits) = make(paywall)
        await model.load()
        #expect(model.phase == .loadFailed(Flows.Failure(.network)))
        #expect(model.offer == nil)
        await model.choose(.yearly)
        #expect(paywall.chosen.isEmpty && exits.all.isEmpty)
        await model.retry()
        #expect(model.phase == .loadFailed(Flows.Failure(.network)))
        #expect(paywall.offers == 2)
        paywall.failsOffer = false
        await model.retry()
        #expect(model.phase == .ready && model.offer == SamplePaywall.offer)
        #expect(paywall.offers == 3)
        // try again is only for a failed load
        await model.retry()
        #expect(paywall.offers == 3)
    }

    @Test("nobody is trapped: when the plans can't be loaded the person can carry on, once; with plans on screen there is no way past")
    func carriesOnOnlyWithoutPlans() async {
        let paywall = HeldPaywall()
        paywall.failsOffer = true
        let (model, exits) = make(paywall)
        model.carryOn()
        #expect(exits.all.isEmpty, "still loading: not yet")
        await model.load()
        model.carryOn()
        model.carryOn()
        #expect(exits.all == [.plansUnavailable])
        #expect(model.phase == .left(.plansUnavailable))

        let (ready, readyExits) = make(HeldPaywall())
        await ready.load()
        ready.carryOn()
        #expect(readyExits.all.isEmpty && ready.phase == .ready)
    }

    @Test("either plan goes on once, when the purchase is confirmed", arguments: [PaywallModel.Choice.yearly, .monthly])
    func choosesOnce(_ choice: PaywallModel.Choice) async {
        let paywall = SamplePaywall()
        let (model, exits) = make(paywall)
        await model.load()
        await model.choose(choice)
        await model.choose(choice)
        await model.choose(choice == .yearly ? .monthly : .yearly)
        await model.restore()
        #expect(exits.all == [.subscribed(choice)])
        #expect(model.phase == .left(.subscribed(choice)))
        #expect(model.offer != nil, "the buttons stay until the page goes")
        #expect(paywall.choices == 1)
    }

    @Test("the plan sent to the seam is the one tapped, and nothing else can start while it is being bought")
    func sendsTheTappedPlan() async {
        let paywall = HeldPaywall()
        let (model, exits) = make(paywall)
        await model.load()
        async let done: Void = model.choose(.monthly)
        while !paywall.isAnswering {
            await Task.yield()
        }
        #expect(paywall.chosen.map(\.period) == [.month])
        #expect(model.busy == .buying(.monthly))
        // a second tap, restore and the pill do nothing while the seam answers
        await model.choose(.yearly)
        await model.restore()
        await model.confirm()
        #expect(paywall.chosen.count == 1 && paywall.restores == 0 && paywall.confirms == 0)
        paywall.answer(.subscribed)
        await done
        #expect(model.busy == nil)
        #expect(exits.all == [.subscribed(.monthly)])
    }

    @Test("what isn't a confirmed purchase keeps the plans, hands nothing on, and says its own line", arguments: [
        (Flows.Purchase.cancelled, nil as PaywallModel.Notice?),
        (.failed(Flows.Failure(.network)), .offline),
        (.failed(Flows.Failure(.server)), .purchaseFailed),
        (.pending, .pending),
        (.otherAccount, .otherAccount),
        (.unconfirmed(Flows.Failure(.unreachable)), .unconfirmed),
    ])
    func notSubscribed(_ purchase: Flows.Purchase, _ notice: PaywallModel.Notice?) async {
        let paywall = HeldPaywall()
        let (model, exits) = make(paywall)
        await model.load()
        await buy(.yearly, on: model, paywall, answering: purchase)
        #expect(exits.all.isEmpty)
        #expect(model.phase == .ready && model.offer == SamplePaywall.offer && model.busy == nil)
        #expect(model.notice == notice)
        #expect(model.notices == (notice == nil ? 0 : 1))
    }

    @Test("a new tap clears the last line: a closed sheet after a failure leaves the page quiet")
    func newTapClearsTheLine() async {
        let paywall = HeldPaywall()
        let (model, _) = make(paywall)
        await model.load()
        await buy(.yearly, on: model, paywall, answering: .failed(Flows.Failure(.server)))
        #expect(model.notice == .purchaseFailed)
        await buy(.monthly, on: model, paywall, answering: .cancelled)
        #expect(model.notice == nil)
    }

    @Test("waiting for approval: check again asks; still waiting stays, approved goes on with the plan that was tapped")
    func pendingThenApproved() async {
        let paywall = HeldPaywall()
        let (model, exits) = make(paywall)
        await model.load()
        // nothing to ask about yet
        await model.confirm()
        #expect(paywall.confirms == 0)
        await buy(.monthly, on: model, paywall, answering: .pending)
        await model.confirm()
        #expect(paywall.confirms == 1)
        #expect(model.notice == .pending && model.notices == 2, "said again, so VoiceOver hears it again")
        #expect(exits.all.isEmpty)
        paywall.confirmAnswer = .subscribed
        await model.confirm()
        #expect(exits.all == [.subscribed(.monthly)])
    }

    @Test("a purchase the server hasn't confirmed: try again sends it again, and each answer has its line", arguments: [
        (Flows.Purchase.unconfirmed(Flows.Failure(.network)), PaywallModel.Notice.unconfirmed),
        (.pending, .unconfirmed),
        (.otherAccount, .otherAccount),
        (.failed(Flows.Failure(.server)), .purchaseFailed),
    ])
    func unconfirmedThenAgain(_ answer: Flows.Purchase, _ notice: PaywallModel.Notice) async {
        let paywall = HeldPaywall()
        let (model, exits) = make(paywall)
        await model.load()
        await buy(.yearly, on: model, paywall, answering: .unconfirmed(Flows.Failure(.unreachable)))
        paywall.confirmAnswer = answer
        await model.confirm()
        #expect(model.notice == notice)
        #expect(exits.all.isEmpty)
    }

    @Test("restore: restored goes on; every other answer says its line, a closed sign-in says nothing", arguments: [
        (Flows.Restore.nothing, PaywallModel.Notice.nothingToRestore as PaywallModel.Notice?),
        (.otherAccount, .otherAccount),
        (.offline, .offline),
        (.failed(Flows.Failure(.server)), .restoreFailed),
        (.cancelled, nil),
    ])
    func restoreOutcomes(_ outcome: Flows.Restore, _ notice: PaywallModel.Notice?) async {
        let paywall = HeldPaywall()
        paywall.restoreAnswer = outcome
        let (model, exits) = make(paywall)
        await model.load()
        await model.restore()
        #expect(paywall.restores == 1)
        #expect(model.notice == notice && model.busy == nil)
        #expect(exits.all.isEmpty && model.phase == .ready)
    }

    @Test("restore works with or without the plans on screen, and a restored plan goes on once")
    func restores() async {
        let paywall = HeldPaywall()
        paywall.failsOffer = true
        paywall.restoreAnswer = .restored
        let (model, exits) = make(paywall)
        await model.load()
        await model.restore()
        await model.restore()
        #expect(exits.all == [.restored])
        #expect(paywall.restores == 1)
        // nothing asks Apple without the tap
        let untouched = HeldPaywall()
        let (other, _) = make(untouched)
        await other.load()
        #expect(untouched.restores == 0)
    }

    @Test("play nudges the lit plan and never moves the page or the phase")
    func nudge() async {
        let (model, exits) = make(SamplePaywall())
        model.nudge()
        #expect(model.nudges == 0) // nothing on screen yet
        await model.load()
        let before = model.phase
        model.nudge()
        model.nudge()
        #expect(model.nudges == 2)
        #expect(model.phase == before)
        #expect(exits.all.isEmpty)
    }

    @Test("the mini-player keeps Paper's words and line (founder 26 Oct night)")
    func teaseIsPaper() {
        #expect(PaywallModel.Tease.paper.title == "the week you started")
        #expect(PaywallModel.Tease.paper.subline == "your first episode · 4:24 left")
        #expect(PaywallModel.Tease.paper.progress == 0.6)
    }

    @Test("copy is Paper's, minus the two lines the founder removed")
    func copy() {
        #expect(PaywallPage.headline == "hear the rest, and one every week.")
        #expect(PaywallPage.links == ["restore", "privacy", "terms"])
        #expect(!PaywallPage.links.contains("not now"))
        #expect(PaywallPage.spokenLabel(for: "restore") == "restore purchases")
        #expect(Benefit.paper.map(\.title) == [
            "wake up to what moved", "see your life, connected", "ask your life anything",
            "know if you're on track", "a podcast about your week", "a journal that talks back",
        ])
        #expect(Benefit.paper.map(\.line) == [
            "a 4-minute brief, made from yesterday", "the people and threads you return to",
            "answers from your days, with sources", "your goals, checked against your real days",
            "every sunday, like the one you just heard", "talk or type; it asks what's next",
        ])
        #expect(Benefit.paper.map(\.turn) == [-6, 0, 5, 0, -5, 0])
        #expect(PlanButton.spoken(plan: SamplePaywall.offer.yearly, saving: "save 20%") == "$239.99 per year, save 20%, after one month free")
        #expect(PlanButton.spoken(plan: SamplePaywall.offer(trialEligible: false).yearly, saving: "save 20%") == "$239.99 per year, save 20%")
        #expect(PlanButton.spoken(plan: SamplePaywall.offer.monthly, saving: nil) == "$24.99 per month")
    }

    @Test("the trial is said in full, with the store's own amount, only to a person who can still have it")
    func trialWording() {
        let eligible = SamplePaywall.offer
        #expect(PaywallWords.terms(for: eligible) == [
            "one month free, then $239.99 a year. cancel anytime in settings.",
            "plans renew automatically until you cancel.",
        ])
        // had it already: no trial is promised, and where to cancel is still said
        let had = SamplePaywall.offer(trialEligible: false)
        #expect(PaywallWords.trialLine(had.yearly) == nil)
        #expect(PaywallWords.terms(for: had) == ["plans renew automatically. cancel anytime in settings."])
        // the amount is whatever the store says, never typed
        let other = Flows.Plan(id: "x", displayPrice: "€9,99", period: .month, trial: Flows.Plan.Trial(count: 7, unit: .day), trialEligible: true)
        #expect(PaywallWords.trialLine(other) == "7 days free, then €9,99 a month. cancel anytime in settings.")
        #expect(PaywallWords.trialWords(Flows.Plan.Trial(count: 1, unit: .week)) == "one week")
        #expect(PaywallWords.trialWords(Flows.Plan.Trial(count: 3, unit: .month)) == "3 months")
    }

    @Test("App Review 3.1.2: the price on a plan button is larger and heavier than the line that says free")
    func amountIsMoreProminentThanTheTrial() {
        // PlanButton draws the price in textMdMedium; the terms are drawn in metaLine
        #expect(RTextStyle.textMdMedium.size > RTextStyle.metaLine.size)
        #expect(RTextStyle.textMdMedium.weight == .medium && RTextStyle.metaLine.weight == .regular)
        // and within the trial line the amount is in the very same sentence as "free"
        let line = PaywallWords.trialLine(SamplePaywall.offer.yearly) ?? ""
        #expect(line.contains("free") && line.contains(SamplePaywall.offer.yearly.displayPrice))
    }

    @Test("every line the page can say is lowercase, short and has no em dash")
    func words() {
        let failures = [Flows.Failure(.network), Flows.Failure(.server)]
        let busy: [PaywallModel.Busy] = [.buying(.yearly), .confirming, .restoring]
        let notices: [PaywallModel.Notice] = [.purchaseFailed, .offline, .pending, .otherAccount, .unconfirmed, .nothingToRestore, .restoreFailed]
        let lines = notices.map(\.line) + notices.compactMap(\.action) + failures.map(PaywallWords.loadFailedLine) + busy.map(PaywallWords.busyLine)
            + PaywallWords.terms(for: SamplePaywall.offer) + PaywallWords.terms(for: SamplePaywall.offer(trialEligible: false))
            + [PaywallWords.carryOn, PaywallWords.loadingPlans, PaywallWords.renewLine(afterTrialLine: true)]
        for line in lines {
            #expect(line == line.lowercased(), "\(line)")
            #expect(!line.contains("—") && !line.contains("–"), "\(line)")
            #expect(line.count <= 90, "\(line)")
        }
        #expect(PaywallWords.loadFailedLine(Flows.Failure(.network)) == "you're offline. the plans need a connection.")
        #expect(PaywallWords.loadFailedLine(Flows.Failure(.server)) == "the plans didn't load.")
        // the two lines that can be asked again have a pill; something that went wrong is said as an error
        #expect(notices.filter { $0.action != nil } == [.pending, .unconfirmed])
        #expect(notices.filter(\.isError) == [.purchaseFailed, .unconfirmed, .restoreFailed])
    }

    @Test("the launcher's paywall states exist, one for each state a real purchase adds")
    func launcherStates() {
        #expect(PaywallScenario.allCases.map(\.rawValue) == [
            "paywall", "paywall-still", "paywall-nudge", "paywall-loading", "paywall-load-failed", "paywall-no-trial",
            "paywall-pending", "paywall-other-account", "paywall-unconfirmed", "paywall-failed", "paywall-nothing-to-restore",
            "paywall-over-reply", "paywall-over-asking",
        ])
        #expect(PaywallScenario.allCases.compactMap(\.over) == [.reply, .asking])
        // only the flow's own state leaves the page; every held state keeps its frame
        #expect(PaywallScenario.allCases.filter { $0.answer == .subscribed } == [.paywall])
    }

    @Test("the held launcher states keep the plans after a stray tap")
    func heldStatesKeepPlans() async {
        let (model, exits) = make(SamplePaywall(answer: .cancelled))
        await model.load()
        await model.choose(.yearly)
        #expect(exits.all.isEmpty)
        #expect(model.offer == SamplePaywall.offer)
    }
}

struct NudgeRulesTests {
    @Test("Reduce Motion: the nudge doesn't move (the haptic alone)")
    func reduceMotion() {
        #expect(NudgeRules.moves(reduceMotion: false))
        #expect(!NudgeRules.moves(reduceMotion: true))
    }

    @Test("haptics: at most one per 80 ms (motion.duration.instant)")
    func hapticGate() {
        var rules = NudgeRules()
        let start = ContinuousClock.now
        let fired = [0, 40, 79, 80, 100, 400].map { rules.allowHaptic(at: start.advanced(by: .milliseconds($0))) }
        #expect(fired == [true, false, false, true, false, true])
    }

    @Test("one play tap gives one haptic: the nudge's, so the well's press haptic is off on the paywall")
    @MainActor
    func onePlayTapOneHaptic() {
        // the well would add haptic.press on the press, and the nudge adds haptic.select at its peak,
        // ~motion.duration.fast later (past the 80 ms gate): two per tap unless the well's is off
        #expect(PaywallPage.playTapPressHaptic == nil)
        var rules = NudgeRules()
        let tap = ContinuousClock.now
        let peak = tap.advanced(by: .seconds(RNumber.motionDurationFast))
        let fired = rules.allowHaptic(at: peak)
        #expect(fired)
    }

    @Test("PW-Q9: play on the paywall's little player tells VoiceOver what it does")
    @MainActor
    func playHint() {
        #expect(PaywallPage.playHint == "the rest comes with a plan")
    }
}

/// F330 (founder, 16 Nov: "the paywall should be better than this, and it should have an animation that loads up
/// into the top area"): the paywall builds up behind the first episode as it lands in the mini player, top to
/// bottom, and each benefit's drawing comes alive once its row has landed.
struct PaywallBuildTests {
    @Test("the parts rise in reading order: the six benefits, the plans, the links (the headline arrives with the player)")
    func order() {
        let count = Benefit.paper.count
        let parts = (0 ..< count).map(PaywallBuild.benefit) + [PaywallBuild.plans(benefits: count), PaywallBuild.links(benefits: count)]
        #expect(parts == Array(0 ..< count + 2))
        let delays = parts.map(PaywallBuild.delay)
        #expect(delays.first == 0)
        #expect(zip(delays.dropFirst(), delays).allSatisfy { $0 > $1 }, "each part follows the one above it")
        #expect((delays.last ?? 0) < 1, "the whole page is up within a second of starting")
    }

    @Test("each part starts below its place, so it rises up into the top area")
    func rises() {
        #expect(PaywallBuild.rise > 0)
    }

    @Test("pulled up behind the collapsing sheet, the build starts during the collapse; a relaunch builds at once")
    func startsWithTheLanding() {
        let behindTheSheet = PaywallBuild.start(collapsing: true)
        #expect(behindTheSheet > 0)
        #expect(behindTheSheet < FirstEpisodeHandOver.collapseResponse, "before the sheet has landed: one move, not two")
        #expect(PaywallBuild.start(collapsing: false) < behindTheSheet)
    }

    @Test("a drawing comes alive only after its row has landed, one row after another")
    func aliveAfterLanding() {
        let times = Benefit.paper.indices.map(PaywallBuild.alive)
        for (index, time) in times.enumerated() {
            #expect(time > PaywallBuild.delay(part: PaywallBuild.benefit(index)))
        }
        #expect(zip(times.dropFirst(), times).allSatisfy { $0 > $1 })
    }

    @Test("Reduce Motion: a drawing is at rest whether or not it has come alive")
    @MainActor
    func reduceMotionRests() {
        #expect(BenefitTile.rests(alive: false, reduceMotion: true))
        #expect(BenefitTile.rests(alive: true, reduceMotion: false))
        #expect(!BenefitTile.rests(alive: false, reduceMotion: false))
    }
}
