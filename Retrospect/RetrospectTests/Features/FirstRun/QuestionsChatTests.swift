import Foundation
import Observation
@testable import Retrospect
import SwiftUI
import Testing

/// O.chat: the questions as one running chat (`Flows.chatInFirstRun`). The switch is off by default and, off, the
/// page is the page as it was. On: every line in the order it was said, one smaller question after a very short
/// answer, a real reason for "why do you ask?", and commands that work typed as well as spoken.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct QuestionsChatTests {
    typealias Key = Flows.QuestionKey
    typealias Chat = Flows.FirstRunChat
    private let core = Flows.FirstRunQuestion.core

    private func text(_ key: Key) -> String {
        core.first { $0.key == key }?.text ?? ""
    }

    /// "retro: …" and "you: …", in order.
    private func said(_ model: QuestionsModel) -> [String] {
        model.chatLines.map { ($0.speaker == .retro ? "retro: " : "you: ") + $0.text }
    }

    private func typed(_ data: TypedFirstRun, kept: [Key: String] = [:], part: QuestionsModel.Part = .whole) async -> QuestionsModel {
        let model = QuestionsModel(data: data, part: part, kept: kept)
        model.startChat()
        await model.appear()
        return model
    }

    private func spoken(_ data: VoicedFirstRun) async -> QuestionsModel {
        let model = QuestionsModel(data: data)
        model.earTail = .zero
        model.ahead.afterthought = .zero
        model.startChat()
        await model.appear()
        await until { model.phase == .listening }
        return model
    }

    private func answer(_ ear: TalkingEar, _ words: String...) {
        for word in words {
            ear.word(word)
        }
        ear.say(.ended)
    }

    /// Everything already due has run.
    private func settle() async {
        for _ in 0 ..< 200 {
            await Task.yield()
        }
    }

    /// Says a short answer to the second question and stops in the quiet moment before Retro replies.
    private func shortAnswerWaits(_ data: VoicedFirstRun, _ model: QuestionsModel, _ clock: TestClock) async {
        model.clock = clock
        model.ahead.afterthought = .milliseconds(400)
        let listens = data.ear.listens
        answer(data.ear, "it's fine.")
        await until { data.sent.count == 2 && data.ear.listens == listens + 1 && data.ear.isOpen }
        await settle()
    }

    private func until(_ condition: () -> Bool) async {
        for _ in 0 ..< 5000 where !condition() {
            await Task.yield()
        }
        #expect(condition(), "did not settle")
    }

    // MARK: The switch

    @Test("the switch is off by default, and the page the host builds has no chat")
    func offByDefault() {
        #expect(!Flows.chatInFirstRun)
        #expect(!QuestionsPageContainer(data: TypedFirstRun()).chats)
        #expect(QuestionsModel(data: TypedFirstRun()).chat == nil)
    }

    @Test("off: a short answer moves on, a typed command is sent as the answer, and no reply is asked for")
    func offChangesNothing() async {
        let data = TypedFirstRun()
        data.reply = "noted."
        let model = QuestionsModel(data: data)
        await model.appear()
        await model.sendTyped("london")
        await model.sendTyped("fine")
        await model.sendTyped("skip")
        #expect(data.sent.map(\.text) == ["london", "fine", "skip"])
        #expect(model.question?.key == .careMost)
        #expect(data.repliesAsked == 0)
        #expect(model.chatLines.isEmpty)
        #expect(model.skippedKeys.isEmpty)
    }

    // MARK: The conversation

    @Test("lines stay in the order they were said: question, answer, reply, next question")
    func inOrder() async {
        let data = TypedFirstRun()
        data.reply = "london. got it."
        let model = await typed(data)
        #expect(said(model) == ["retro: \(text(.namePlace))"])
        await model.sendTyped("london")
        #expect(said(model) == ["retro: \(text(.namePlace))", "you: london", "retro: london. got it.", "retro: \(text(.workingOn))"])
        #expect(data.sent.map(\.key) == [.namePlace])
    }

    @Test("when no reply can be written, the next question is the reply: no stock line is repeated")
    func noReply() async {
        let model = await typed(TypedFirstRun())
        await model.sendTyped("london")
        #expect(said(model) == ["retro: \(text(.namePlace))", "you: london", "retro: \(text(.workingOn))"])
    }

    @Test("reopened: the chat so far comes first, across the pages before and after connect")
    func resumes() async {
        let data = TypedFirstRun()
        data.answeredKeys = [.namePlace, .workingOn]
        let model = await typed(data, kept: [.namePlace: "london", .workingOn: "a small bakery"], part: .rest)
        #expect(said(model) == [
            "retro: \(text(.namePlace))", "you: london",
            "retro: \(text(.workingOn))", "you: a small bakery",
            "retro: \(text(.onYourMind))",
        ])
        await model.appear()
        #expect(model.chatLines.count == 5, "coming back to the page never asks twice")
    }

    @Test("every line keeps its own identity")
    func identities() async {
        let model = await typed(TypedFirstRun())
        await model.sendTyped("london")
        await model.sendTyped("why do you ask?")
        await model.sendTyped("fine")
        let ids = model.chatLines.map(\.id)
        #expect(Set(ids).count == ids.count)
    }

    // MARK: One smaller question

    @Test("a very short answer gets one smaller question; both answers are kept as one")
    func smallerQuestion() async throws {
        let data = TypedFirstRun()
        data.reply = "that sounds heavy."
        let model = await typed(data)
        await model.sendTyped("london")
        await model.sendTyped("fine")
        let smaller = try #require(Chat.whenShort[.workingOn])
        #expect(model.question?.key == .workingOn, "still on the same question")
        #expect(said(model).suffix(2) == ["you: fine", "retro: \(smaller)"])
        await model.sendTyped("ok")
        #expect(data.sent.map(\.text) == ["london", "fine", "fine. ok"])
        #expect(model.question?.key == .onYourMind, "never a second smaller question")
        #expect(said(model).suffix(3) == ["you: ok", "retro: that sounds heavy.", "retro: \(text(.onYourMind))"])
    }

    @Test("what earns a smaller question, and what stands", arguments: [
        ("fine", Key.workingOn, true), ("my health", .careMost, true), ("um, sleep", .struggle, true),
        ("london", .namePlace, false), ("nothing", .struggle, false), ("Not really.", .onYourMind, false),
        ("a small bakery with my brother", .workingOn, false), ("um", .onYourMind, false),
    ])
    func earns(answer: String, key: Key, smaller: Bool) {
        #expect((Chat.smallerQuestion(after: answer, to: key) != nil) == smaller)
    }

    @Test("\"i don't know\" gets the easier question, not the closer one")
    func unsure() {
        #expect(Chat.smallerQuestion(after: "i don't know", to: .struggle) == Chat.whenUnsure[.struggle])
    }

    @Test("going back and answering afresh replaces the answer, with nothing left over from the smaller question")
    func backStartsAfresh() async {
        let data = TypedFirstRun()
        let model = await typed(data)
        await model.sendTyped("london")
        await model.sendTyped("fine")
        await model.sendTyped("the oven broke")
        await model.sendTyped("go back")
        #expect(model.question?.key == .workingOn)
        model.draft = ""
        await model.sendTyped("a small bakery with my brother")
        #expect(data.sent.last?.text == "a small bakery with my brother")
    }

    // MARK: Not kept

    @Test("an answer that isn't kept leaves the chat and waits in the field; sent again, it lands once")
    func notKept() async {
        let data = TypedFirstRun()
        let model = await typed(data)
        await model.sendTyped("london")
        await model.sendTyped("fine")
        data.fails = true
        await model.sendTyped("the oven broke")
        #expect(model.offline)
        #expect(model.draft == "the oven broke", "only the newest words, not the ones already kept")
        #expect(!said(model).contains("you: the oven broke"))
        data.fails = false
        await model.sendTyped(model.draft)
        #expect(data.sent.last?.text == "fine. the oven broke")
        #expect(said(model).count { $0 == "you: the oven broke" } == 1)
    }

    @Test("words typed while Retro is replying wait for the next question; nothing is sent twice or lost")
    func typedAhead() async {
        let data = TypedFirstRun()
        data.holdsReply = true
        let model = await typed(data)
        let sending = Task { await model.sendTyped("london") }
        await until { model.isReplying && data.repliesAsked == 1 }
        await model.sendTyped("a bakery")
        #expect(data.sent.count == 1)
        #expect(model.draft == "a bakery")
        data.letReplyGo("got it, london.")
        await sending.value
        #expect(model.question?.key == .workingOn)
        #expect(model.draft == "a bakery")
    }

    // MARK: Commands, typed

    @Test("typed \"why do you ask?\" gets this question's reason; nothing is sent")
    func askedWhy() async throws {
        let data = TypedFirstRun()
        let model = await typed(data)
        await model.sendTyped("why do you ask?")
        #expect(try said(model).suffix(2) == ["you: why do you ask?", "retro: \(#require(Chat.reasons[.namePlace]))"])
        #expect(data.sent.isEmpty)
        #expect(model.question?.key == .namePlace)
    }

    @Test("typed \"skip\" and \"repeat that\" are done, not sent")
    func typedCommands() async {
        let data = TypedFirstRun()
        let model = await typed(data)
        await model.sendTyped("repeat that")
        #expect(said(model).suffix(2) == ["you: repeat that", "retro: \(text(.namePlace))"])
        await model.sendTyped("skip")
        #expect(said(model).suffix(3) == ["you: skip", "retro: \(VoiceRules.skipLine)", "retro: \(text(.workingOn))"])
        #expect(data.sent.isEmpty)
        #expect(model.skippedKeys == [.namePlace])
    }

    @Test("typed \"go back\" on the first question says there is nothing before it")
    func nothingBefore() async {
        let model = await typed(TypedFirstRun())
        await model.sendTyped("go back")
        #expect(said(model).last == "retro: \(Chat.nothingBefore)")
        #expect(model.question?.key == .namePlace)
    }

    // MARK: Spoken

    @Test("spoken: the words show as they are heard, then stay as the same line once kept")
    func heardBecomesTheLine() async {
        let data = VoicedFirstRun()
        let model = await spoken(data)
        data.ear.word("i'm in")
        await until { model.chatLines.last?.text == "i'm in" }
        let hearing = model.chatLines.last?.id
        #expect(model.chatLines.last.map(model.isPending) == true)
        data.ear.word("london.")
        data.ear.say(.ended)
        await until { model.question?.key == .workingOn && model.phase == .listening }
        #expect(model.chatLines.first { $0.speaker == .person }?.id == hearing)
        #expect(said(model) == [
            "retro: \(text(.namePlace))", "you: i'm in london.", "retro: you're in london. got it.", "retro: \(text(.workingOn))",
        ])
    }

    @Test("spoken: a short answer is asked out loud for a little more, and both are kept as one")
    func spokenSmaller() async throws {
        let data = VoicedFirstRun()
        let model = await spoken(data)
        answer(data.ear, "london.")
        await until { model.question?.key == .workingOn && model.phase == .listening }
        answer(data.ear, "it's fine.")
        let smaller = try #require(Chat.whenShort[.workingOn])
        await until { data.speaker.lines.last == smaller && model.phase == .listening }
        #expect(data.reflected.count == 1, "no reply is written for half an answer")
        answer(data.ear, "the oven", "keeps breaking.")
        await until { model.question?.key == .onYourMind && model.phase == .listening }
        #expect(data.sent.last == VoiceSent(key: .workingOn, text: "it's fine. the oven keeps breaking.", given: .voice))
        #expect(said(model).contains("you: the oven keeps breaking."))
    }

    @Test("spoken: \"why do you ask?\" is answered out loud with this question's reason")
    func spokenWhy() async {
        let data = VoicedFirstRun()
        let model = await spoken(data)
        answer(data.ear, "why do you", "ask?")
        await until { data.speaker.lines.count == 2 && model.phase == .listening }
        #expect(data.speaker.lines.last == Chat.reasons[.namePlace])
        #expect(data.sent.isEmpty)
    }

    // MARK: What the review found (24 Dec)

    @Test("a second answer that starts with the first one's letters is kept whole", arguments: [
        ("sleep", "sleeping through my alarm"), ("the raise", "the raise fell through"),
    ])
    func sameStart(first: String, second: String) async {
        let data = TypedFirstRun()
        let model = await typed(data)
        await model.sendTyped("london")
        await model.sendTyped(first)
        data.fails = true
        await model.sendTyped(second)
        #expect(model.draft == second)
        data.fails = false
        await model.sendTyped(model.draft)
        #expect(data.sent.last?.text == "\(first). \(second)")
        #expect(said(model).contains("you: \(second)"))
    }

    @Test("\"repeat that\" says the smaller question again, not the first one")
    func repeatsTheSmaller() async throws {
        let model = await typed(TypedFirstRun())
        await model.sendTyped("london")
        await model.sendTyped("fine")
        await model.sendTyped("repeat that")
        #expect(try said(model).last == "retro: \(#require(Chat.whenShort[.workingOn]))")
    }

    @Test("going back just after a short spoken answer: its smaller question is never asked on the wrong page")
    func backBeforeTheSmaller() async throws {
        let data = VoicedFirstRun()
        let clock = TestClock()
        let model = await spoken(data)
        answer(data.ear, "london.")
        await until { model.question?.key == .workingOn && model.phase == .listening }
        await shortAnswerWaits(data, model, clock)
        model.back()
        await clock.advance(by: .seconds(5))
        await settle()
        #expect(model.question?.key == .namePlace)
        #expect(try !data.speaker.lines.contains(#require(Chat.whenShort[.workingOn])))
        #expect(model.composer == .typing)
        #expect(model.chat?.before[.namePlace] == nil)
    }

    @Test("the app left before the smaller question: the mic stays closed, and coming back asks the smaller one")
    func awayBeforeTheSmaller() async throws {
        let data = VoicedFirstRun()
        let model = await spoken(data)
        answer(data.ear, "london.")
        await until { model.question?.key == .workingOn && model.phase == .listening }
        let smaller = try #require(Chat.whenShort[.workingOn])
        let clock = TestClock()
        await shortAnswerWaits(data, model, clock)
        model.sceneLeft()
        await clock.advance(by: .seconds(5))
        await until { said(model).last == "retro: \(smaller)" && model.composer == .typing }
        await settle()
        #expect(data.speaker.lines.last != smaller)
        #expect(!data.ear.isOpen)
        model.sceneReturned()
        await until { data.speaker.lines.last == smaller && model.phase == .listening }
        #expect(said(model).count { $0 == "retro: \(smaller)" } == 1)
    }

    @Test("an answer that fails after the person went back is kept whole with what was said before it")
    func failsAfterMoving() async {
        let data = TypedFirstRun()
        let model = await typed(data)
        await model.sendTyped("london")
        await model.sendTyped("fine")
        data.holdsAnswer = true
        let sending = Task { await model.sendTyped("the oven broke") }
        await until { model.isSending && data.answerIsWaiting }
        model.back()
        data.letAnswerGo(.failedKept(.network))
        await sending.value
        #expect(model.question?.key == .namePlace)
        data.holdsAnswer = false
        await model.sendTyped("london")
        #expect(model.question?.key == .workingOn, "the answer that wasn't kept is asked for again")
        #expect(model.offline)
        #expect(model.draft == "fine. the oven broke")
        await model.sendTyped(model.draft)
        #expect(data.sent.last?.text == "fine. the oven broke")
        #expect(model.question?.key == .onYourMind)
    }

    @Test("the reply to a page's last answer can be read before the page leaves")
    func lastReplyIsReadable() async {
        let data = TypedFirstRun()
        data.reply = "a bakery with your brother. good."
        let clock = TestClock()
        let model = QuestionsModel(data: data, part: .first, kept: [.namePlace: "london"])
        model.startChat()
        model.clock = clock
        var done = false
        model.onDone = { done = true }
        await model.appear()
        let sending = Task { await model.sendTyped("a small bakery with my brother") }
        await until { said(model).last == "retro: a bakery with your brother. good." }
        #expect(!done)
        #expect(!model.isWritingReply)
        await clock.advance(by: .seconds(5))
        await sending.value
        #expect(done)
    }

    @Test("words typed after a page's last question stay, and are added to that answer")
    func typedAfterTheLast() async {
        let data = TypedFirstRun()
        data.holdsReply = true
        let model = QuestionsModel(data: data, part: .first, kept: [.namePlace: "london"])
        model.startChat()
        var done = false
        model.onDone = { done = true }
        await model.appear()
        let sending = Task { await model.sendTyped("a small bakery with my brother") }
        await until { model.isWritingReply && data.repliesAsked == 1 }
        model.draft = "and a van"
        data.letReplyGo("")
        await sending.value
        #expect(!done)
        #expect(model.draft == "and a van")
        #expect(said(model).last == "retro: \(Chat.goOn)")
        data.holdsReply = false
        await model.sendTyped(model.draft)
        #expect(data.sent.last?.text == "a small bakery with my brother. and a van")
        #expect(done)
    }

    @Test("going back while the last reply is being written: the page stays where they went")
    func backDuringTheLastReply() async {
        let data = TypedFirstRun()
        data.holdsReply = true
        let model = QuestionsModel(data: data, part: .first, kept: [.namePlace: "london"])
        model.startChat()
        var done = false
        model.onDone = { done = true }
        await model.appear()
        let sending = Task { await model.sendTyped("a small bakery with my brother") }
        await until { model.isWritingReply && data.repliesAsked == 1 }
        model.back()
        #expect(!model.isReplying, "the question they went to takes an answer at once")
        data.letReplyGo("a bakery. good.")
        await sending.value
        #expect(!done)
        #expect(model.question?.key == .namePlace)
        await model.sendTyped("london")
        #expect(done)
    }

    @Test("the mic tapped while a reply is being written opens with the next question; nothing said is lost")
    func micDuringReply() async {
        let data = VoicedFirstRun()
        let (written, writer) = AsyncStream.makeStream(of: String.self)
        data.reflection = { await written.first { _ in true } }
        let model = await spoken(data)
        model.typeInstead()
        let sending = Task { await model.sendTyped("london") }
        await until { model.isWritingReply && data.reflected.count == 1 }
        model.tapMic()
        #expect(model.composer == .typing)
        writer.yield("you're in london.")
        await sending.value
        await until { model.question?.key == .workingOn && model.phase == .listening }
    }

    @Test("VoiceOver: nothing is sent for the old question while its reply is read out")
    func voiceOverReply() async {
        let data = TypedFirstRun()
        data.reply = "london. got it."
        let clock = TestClock()
        let model = await typed(data)
        model.voiceOver = true
        model.clock = clock
        let sending = Task { await model.sendTyped("london") }
        await until { said(model).last == "retro: london. got it." }
        await model.sendTyped("a bakery")
        #expect(data.sent.map(\.text) == ["london"])
        #expect(model.draft == "a bakery")
        await clock.advance(by: .seconds(5))
        await sending.value
        #expect(model.question?.key == .workingOn)
        #expect(model.draft == "a bakery")
    }

    @Test("spoken \"go back\" on the first question is answered, and it listens again")
    func spokenNothingBefore() async {
        let data = VoicedFirstRun()
        let model = await spoken(data)
        answer(data.ear, "go", "back")
        await until { data.speaker.lines.last == Chat.nothingBefore && model.phase == .listening }
        #expect(said(model).suffix(2) == ["you: go back", "retro: \(Chat.nothingBefore)"])
    }

    @Test("the page left in the quiet moment after a short answer: nothing is asked and the mic stays closed")
    func leftBeforeTheSmaller() async throws {
        let data = VoicedFirstRun()
        let model = await spoken(data)
        answer(data.ear, "london.")
        await until { model.question?.key == .workingOn && model.phase == .listening }
        let clock = TestClock()
        await shortAnswerWaits(data, model, clock)
        model.disappear()
        await clock.advance(by: .seconds(5))
        await settle()
        #expect(try !data.speaker.lines.contains(#require(Chat.whenShort[.workingOn])))
        #expect(!data.ear.isOpen)
    }

    @Test("spoken \"repeat that\" says the smaller question again")
    func spokenRepeatsTheSmaller() async throws {
        let data = VoicedFirstRun()
        let model = await spoken(data)
        answer(data.ear, "london.")
        await until { model.question?.key == .workingOn && model.phase == .listening }
        answer(data.ear, "it's fine.")
        let smaller = try #require(Chat.whenShort[.workingOn])
        await until { data.speaker.lines.last == smaller && model.phase == .listening }
        let lines = data.speaker.lines.count
        answer(data.ear, "repeat", "that")
        await until { data.speaker.lines.count == lines + 1 && model.phase == .listening }
        #expect(data.speaker.lines.last == smaller)
    }

    @Test("spoken \"go back\" is never left behind as the question's draft")
    func backLeavesNoDraft() async {
        let data = VoicedFirstRun()
        let model = await spoken(data)
        answer(data.ear, "london.")
        await until { model.question?.key == .workingOn && model.phase == .listening }
        answer(data.ear, "go", "back")
        await until { model.question?.key == .namePlace }
        #expect(model.drafts[.workingOn] == nil)
    }

    /// The first part's last question on screen, with a reply the test holds back.
    private func onTheLast(
        _ data: TypedFirstRun,
        kept: [Key: String] = [.namePlace: "london"],
        part: QuestionsModel.Part = .first,
        done: @escaping () -> Void
    ) async -> QuestionsModel {
        data.holdsReply = true
        let model = QuestionsModel(data: data, part: part, kept: kept)
        model.startChat()
        model.onDone = done
        await model.appear()
        return model
    }

    @Test("something begun and cleared after the last question is never a dead end: the page offers the way on")
    func clearedAfterTheLast() async {
        let data = TypedFirstRun()
        var done = false
        let model = await onTheLast(data) { done = true }
        #expect(!model.canMoveOn)
        let sending = Task { await model.sendTyped("a small bakery with my brother") }
        await until { model.isWritingReply && data.repliesAsked == 1 }
        model.draft = "a"
        data.letReplyGo("")
        await sending.value
        #expect(!done)
        #expect(!model.canMoveOn)
        model.draft = ""
        #expect(model.canMoveOn)
        await model.moveOn()
        #expect(done)
    }

    @Test("a space typed during the last reply doesn't hold the page")
    func spaceAfterTheLast() async {
        let data = TypedFirstRun()
        var done = false
        let model = await onTheLast(data) { done = true }
        let sending = Task { await model.sendTyped("a small bakery with my brother") }
        await until { model.isWritingReply && data.repliesAsked == 1 }
        model.draft = " "
        data.letReplyGo("")
        await sending.value
        #expect(done)
    }

    @Test("back to connect during a reply stays there: the page doesn't finish behind them")
    func backOffThePage() async {
        let data = TypedFirstRun()
        var events: [String] = []
        let model = await onTheLast(data, kept: [.careMost: "my brother", .struggle: "sleep"], part: .rest) { events.append("done") }
        model.onBack = { events.append("back") }
        let sending = Task { await model.sendTyped("the call on thursday, mostly") }
        await until { model.isWritingReply && data.repliesAsked == 1 }
        model.back()
        data.letReplyGo("")
        await sending.value
        #expect(events == ["back"])
    }

    @Test("words typed while \"skip\" on the last question is being read answer it after all")
    func typedAfterSkippingTheLast() async {
        let data = TypedFirstRun()
        var done = false
        let model = await onTheLast(data) { done = true }
        let clock = TestClock()
        model.clock = clock
        let skipping = Task { await model.sendTyped("skip") }
        await until { model.isReplying }
        await settle()
        #expect(!done, "the line can be read first")
        model.draft = "actually a bakery"
        await clock.advance(by: .seconds(5))
        await skipping.value
        #expect(!done)
        #expect(model.draft == "actually a bakery")
        #expect(model.skippedKeys.isEmpty)
    }

    @Test("two answers that weren't kept are both asked for again")
    func twoUnkept() async {
        let data = TypedFirstRun()
        let model = await typed(data)
        await model.sendTyped("london")
        await model.sendTyped("fine")
        data.fails = true
        data.holdsAnswer = false
        await model.sendTyped("the oven broke")
        model.back()
        await model.sendTyped("leeds")
        data.fails = false
        await model.sendTyped(model.draft)
        #expect(model.question?.key == .workingOn)
        #expect(model.draft == "the oven broke")
        await model.sendTyped(model.draft)
        #expect(data.sent.last?.text == "fine. the oven broke", "the first answer is not lost on the way")
    }

    @Test("words begun for the smaller question and left there still join the first answer")
    func begunThenBack() async {
        let data = TypedFirstRun()
        let model = await typed(data)
        await model.sendTyped("london")
        await model.sendTyped("fine")
        model.draft = "the oven broke"
        model.back()
        await model.sendTyped("leeds")
        #expect(model.question?.key == .onYourMind)
        model.back()
        #expect(model.draft == "the oven broke")
        await model.sendTyped(model.draft)
        #expect(data.sent.last?.text == "fine. the oven broke")
    }

    // MARK: The words

    @Test("every question asked has a reason, and a smaller question unless one word is a whole answer")
    func wordsForEveryQuestion() {
        for question in core {
            #expect(Chat.reasons[question.key] != nil)
            guard question.key != .namePlace else { continue }
            #expect(Chat.whenShort[question.key] != nil)
            #expect(Chat.whenUnsure[question.key] != nil)
        }
    }

    @Test("lines by one speaker sit closer than a change of speaker")
    func gaps() {
        let retro = QuestionsChat.Line(id: 0, speaker: .retro, text: "a")
        let person = QuestionsChat.Line(id: 1, speaker: .person, text: "b")
        let same = QuestionsChatThread<EmptyView>.gap(before: retro, after: retro)
        #expect(same < QuestionsChatThread<EmptyView>.gap(before: person, after: retro))
        #expect(QuestionsChatThread<EmptyView>.gap(before: retro, after: nil) == 0)
    }
}

/// A first run that is typed: no ear, no voice, and a reply the test controls.
@MainActor
@Observable
final class TypedFirstRun: Flows.FirstRun {
    let questions = Flows.FirstRunQuestion.core
    var answeredKeys: Set<Flows.QuestionKey> = []
    @ObservationIgnored var reply: String?
    @ObservationIgnored var fails = false
    @ObservationIgnored var holdsReply = false
    @ObservationIgnored private(set) var repliesAsked = 0
    @ObservationIgnored private(set) var sent: [VoiceSent] = []
    @ObservationIgnored private var waiting: CheckedContinuation<String?, Never>?
    @ObservationIgnored var holdsAnswer = false
    @ObservationIgnored private var saving: CheckedContinuation<Flows.AnswerOutcome, Never>?

    var answerIsWaiting: Bool {
        saving != nil
    }

    func letAnswerGo(_ outcome: Flows.AnswerOutcome) {
        saving?.resume(returning: outcome)
        saving = nil
    }

    func reflect(question _: String, answer _: String) async -> String? {
        repliesAsked += 1
        guard holdsReply else { return reply }
        return await withCheckedContinuation { waiting = $0 }
    }

    func letReplyGo(_ line: String) {
        waiting?.resume(returning: line)
        waiting = nil
    }

    func answer(_ key: Flows.QuestionKey, text: String, given: Flows.FirstRunQuestion.Given) async -> Flows.AnswerOutcome {
        guard !fails else { return .failedKept(.network) }
        if holdsAnswer {
            return await withCheckedContinuation { saving = $0 }
        }
        sent.append(VoiceSent(key: key, text: text, given: given))
        answeredKeys.insert(key)
        return .saved
    }

    func finishQuestions() async {}
}
