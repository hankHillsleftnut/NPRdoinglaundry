import Foundation
@testable import Retrospect
import Testing

/// O.connect-mid (change 44, F150): privacy and connect sit in the middle of the questions. A questions page
/// asks a part of them: the first half hands on without finishing the seam, the rest finishes it once; back on
/// the rest's first question leaves for connect; VoiceOver counts over all of them; each page's part of the
/// bar starts where the one before stopped; and a relaunch starts where the kept answers say the person was.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct QuestionsPartsTests {
    typealias Key = Flows.QuestionKey
    typealias Part = QuestionsModel.Part

    private let core = Flows.FirstRunQuestion.core
    private let firstKeys: [Key] = [.namePlace, .workingOn]
    private let restKeys: [Key] = [.onYourMind, .careMost, .struggle]

    /// A sample seam with these questions already answered.
    private func seam(answered: [Key] = []) async -> SampleFirstRunData {
        let data = SampleFirstRunData(scenario: .questions)
        for key in answered {
            _ = await data.answer(key, text: "kept.", given: .typed)
        }
        return data
    }

    @Test("the split is half, rounded down: two of the five questions come before privacy and connect (four of eight or nine)")
    func split() {
        #expect(Part.firstCount(of: 5) == 2)
        #expect(Part.firstCount(of: 9) == 4)
        #expect(Part.firstCount(of: 8) == 4)
        #expect(Part.firstCount(of: 1) == 0)
        #expect(Part.firstCount(of: 0) == 0)
        #expect(Part.first.range(of: 5) == 0 ..< 2)
        #expect(Part.rest.range(of: 5) == 2 ..< 5)
        #expect(Part.whole.range(of: 5) == 0 ..< 5)
        let parts = QuestionsModel.parts(of: core)
        #expect(parts.first.map(\.key) == firstKeys)
        #expect(parts.rest.map(\.key) == restKeys)
        #expect(Part.first.finishesSeam == false)
        #expect(Part.rest.finishesSeam && Part.whole.finishesSeam)
    }

    @Test("the first part asks two, counts over all five, and hands on without finishing the seam")
    func firstHandsOn() async {
        let data = await seam()
        let page = QuestionsModel(data: data, part: .first)
        var done = 0
        page.onDone = { done += 1 }
        #expect(page.questions.map(\.key) == firstKeys)
        #expect(page.stepLabel == "step 1 of 5")
        #expect(page.canGoBack == false)
        for _ in page.questions {
            await page.send("an answer.")
        }
        #expect(page.stepLabel == "step 2 of 5")
        #expect(done == 1)
        #expect(data.finishCount == 0, "more questions follow privacy and connect")
        #expect(data.answerCount == 2)
    }

    @Test("the rest asks three from 'step 3 of 5' and finishes the seam once, on the last answer")
    func restFinishes() async {
        let data = await seam(answered: firstKeys)
        let page = QuestionsModel(data: data, part: .rest)
        var done = 0
        page.onDone = { done += 1 }
        #expect(page.questions.map(\.key) == restKeys)
        #expect(page.question?.key == .onYourMind)
        #expect(page.stepLabel == "step 3 of 5")
        #expect(page.progress == QuestionsModel.restProgress.lowerBound)
        for _ in page.questions.dropLast() {
            await page.send("an answer.")
        }
        #expect(done == 0)
        #expect(data.finishCount == 0)
        await page.send("the last answer.")
        #expect(page.stepLabel == "step 5 of 5")
        #expect(abs(page.progress - QuestionsModel.restProgress.upperBound) < 0.0001)
        #expect(done == 1)
        #expect(data.finishCount == 1)
    }

    @Test("a relaunch part-way through the rest opens on the next unanswered question; all answered hands straight on, finishing the seam if it wasn't")
    func restResumes() async {
        let partWay = await QuestionsModel(data: seam(answered: firstKeys + [.onYourMind]), part: .rest)
        #expect(partWay.question?.key == .careMost)
        #expect(partWay.stepLabel == "step 4 of 5")

        let data = await seam(answered: firstKeys + restKeys)
        let all = QuestionsModel(data: data, part: .rest)
        var done = 0
        all.onDone = { done += 1 }
        await all.appear()
        #expect(done == 1)
        #expect(data.finishCount == 1)
        // finished on an earlier launch: only handed on
        let again = QuestionsModel(data: data, part: .rest, seamFinished: true)
        again.onDone = { done += 1 }
        await again.appear()
        #expect(done == 2)
        #expect(data.finishCount == 1)
    }

    @Test("back on the rest's first question leaves for connect, once; further in, back stays between the questions")
    func backOnQuestionThree() async {
        let data = await seam(answered: firstKeys)
        let page = QuestionsModel(data: data, part: .rest)
        // no way back given (a page on its own): no chevron on its first question, and back does nothing
        #expect(page.canGoBack == false)
        page.back()
        #expect(page.question?.key == .onYourMind)

        var left = 0
        page.onBack = { left += 1 }
        #expect(page.canGoBack)
        #expect(page.backLeaves)
        await page.send("what's on my mind.")
        #expect(page.question?.key == .careMost)
        #expect(page.backLeaves == false)
        page.back()
        #expect(left == 0)
        #expect(page.question?.key == .onYourMind)
        #expect(page.draft == "what's on my mind.")
        page.back()
        #expect(left == 1)
        // the first part never leaves backwards: its first question has no chevron
        #expect(await QuestionsModel(data: seam(), part: .first).canGoBack == false)
    }

    @Test("back from connect opens question two with its words; sent unchanged it hands on again and the seam stays open")
    func backToQuestionTwo() async {
        let data = await seam(answered: firstKeys)
        let kept = Dictionary(uniqueKeysWithValues: firstKeys.map { ($0, "words for \($0.rawValue).") })
        let page = QuestionsModel(data: data, part: .first, kept: kept, cameBack: true)
        var done = 0
        page.onDone = { done += 1 }
        await page.appear()
        #expect(done == 0, "the person came to look: no bounce straight back to connect")
        #expect(page.question?.key == .workingOn)
        #expect(page.stepLabel == "step 2 of 5")
        #expect(page.draft == "words for working.on.")
        await page.send(page.draft)
        #expect(done == 1)
        #expect(data.finishCount == 0)
        page.disappear()
    }

    @Test("the bar never steps back: each page's part starts where the one before stopped, privacy, questions 1–2, connect, questions 3–5, getting ready")
    func barIsContinuous() {
        let first = QuestionsModel.flowProgress(for: .first)
        let rest = QuestionsModel.flowProgress(for: .rest)
        #expect(first == QuestionsModel.firstProgress)
        #expect(rest == QuestionsModel.restProgress)
        #expect(QuestionsModel.flowProgress(for: .whole) == QuestionsModel.flowProgress)
        // privacy, before the first question, leaves the bar as the first question shows it: empty (F322)
        #expect(PrivacyModel.progress.from == first.lowerBound)
        #expect(PrivacyModel.progress.to == first.lowerBound)
        #expect(ConnectModel.progress.from == first.upperBound)
        #expect(rest.lowerBound == ConnectModel.progress.to)
        #expect(GettingReadyModel.progress.from == rest.upperBound)
        // strictly forward, page after page
        let stops = [
            first.lowerBound, first.upperBound, ConnectModel.progress.to, rest.upperBound,
            GettingReadyModel.progress.to,
        ]
        #expect(zip(stops.dropFirst(), stops).allSatisfy { $0 > $1 }, "\(stops)")
        // and question by question inside each part
        for part in [Part.first, .rest] {
            let count = part.range(of: core.count).count
            let range = QuestionsModel.flowProgress(for: part)
            let inside = (0 ..< count).map { QuestionsModel.progress(index: $0, count: count, in: range) }
            #expect(zip(inside.dropFirst(), inside).allSatisfy { $0 > $1 })
            #expect(inside.first == range.lowerBound)
            #expect(abs((inside.last ?? 0) - range.upperBound) < 0.0001)
        }
        // a page given its own range keeps it
        #expect(QuestionsModel(data: SampleFirstRunData(scenario: .questions), part: .rest, flowRange: 0.2 ... 0.6).progress == 0.2)
    }

    @Test(
        "where a relaunch starts, from the kept answers alone: the open first-half question, connect after the second, or the rest once any later answer is kept"
    )
    func startStep() {
        func start(_ answered: [Key], heard: Bool? = false, connected: Bool = true) -> LiveFirstRunHost.Step {
            LiveFirstRunHost.Step.startStep(teaseHeard: heard, questions: core, answered: Set(answered), connected: connected)
        }
        #expect(start([]) == .questions)
        #expect(start(Array(firstKeys.prefix(1))) == .questions)
        #expect(start(firstKeys) == .connect)
        #expect(start(firstKeys + [.onYourMind]) == .questionsRest, "connect was passed: never shown again")
        #expect(start(firstKeys + restKeys) == .questionsRest, "all answered: the rest's page hands straight on to getting ready")
        // a gap in the first half is asked first, whatever came after it
        #expect(start([.namePlace, .onYourMind, .careMost, .struggle]) == .questions)
        // unreadable is treated as not heard; heard wins over everything
        #expect(start(firstKeys, heard: nil) == .connect)
        #expect(start([], heard: true) == .paywall)
        #expect(start(firstKeys + restKeys, heard: true) == .paywall)
        // F263: a relaunch never lands past connect without a connected source
        #expect(start(firstKeys + [.onYourMind], connected: false) == .connect)
        #expect(start(firstKeys + restKeys, connected: false) == .connect)
        #expect(start(firstKeys + restKeys, heard: true, connected: false) == .connect)
        #expect(start([], heard: true, connected: false) == .connect)
        // before connect, nothing changes
        #expect(start([], connected: false) == .questions)
        #expect(start(firstKeys, connected: false) == .connect)
        // privacy is never worked out from the answers: it opens first for anyone who has not agreed (5.1.2(i))
        #expect(LiveFirstRunHost.Step.consentGate(start([]), agreed: false).show == .privacy)
        #expect(LiveFirstRunHost.Step.consentGate(start([]), agreed: false).after == .questions)
        #expect(LiveFirstRunHost.Step.consentGate(start([]), agreed: true).show == .questions)
    }
}
