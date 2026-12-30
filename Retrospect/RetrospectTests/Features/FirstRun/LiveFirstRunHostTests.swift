import Foundation
@testable import Retrospect
import Testing

/// FR.b1.root: the live first run on the root. Its steps follow the one plan (`FlowPlan.edges`) restricted to
/// what is built, so there is no second route table; the flags that route into and out of it are per person,
/// erased with the store, never inherited; a relaunch resumes on the live seam's kept answers.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LiveFirstRunHostTests {
    private func settle(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0 ..< 500 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition(), "did not settle")
    }

    @Test("a relaunch after the tease starts on the paywall; false and unreadable start at the questions (with nothing answered)")
    func startStep() {
        let core = Flows.FirstRunQuestion.core
        #expect(LiveFirstRunHost.Step.startStep(teaseHeard: true, questions: core, answered: [], connected: true) == .paywall)
        #expect(LiveFirstRunHost.Step.startStep(teaseHeard: true, questions: core, answered: [], connected: false) == .connect)
        #expect(LiveFirstRunHost.Step.startStep(teaseHeard: false, questions: core, answered: [], connected: false) == .questions)
        #expect(LiveFirstRunHost.Step.startStep(teaseHeard: nil, questions: core, answered: [], connected: false) == .questions)
    }

    @Test("F263: a heard person whose sources can't be read stays on the paywall; only a read that shows none connected opens connect")
    func unreadableSourcesNeverSendAHeardPersonBack() {
        let core = Flows.FirstRunQuestion.core
        let all = Set(core.map(\.key))
        #expect(LiveFirstRunHost.Step.startStep(teaseHeard: true, questions: core, answered: all, connected: nil) == .paywall)
        #expect(LiveFirstRunHost.Step.afterTease(connected: nil) == .paywall)
        #expect(LiveFirstRunHost.Step.afterTease(connected: true) == .paywall)
        #expect(LiveFirstRunHost.Step.afterTease(connected: false) == .connect)
        // before the tease, unknown still never skips connect (its page reads the sources again)
        #expect(LiveFirstRunHost.Step.startStep(teaseHeard: false, questions: core, answered: all, connected: nil) == .connect)
        #expect(LiveFirstRunHost.Step.startStep(teaseHeard: nil, questions: core, answered: all, connected: nil) == .connect)
        // a read that did not land is unknown, whatever list is held; one that landed is the list's answer
        func source(_ id: String, _ state: Flows.ConnectSource.State) -> Flows.ConnectSource {
            Flows.ConnectSource(id: id, name: id, purpose: "", symbol: "calendar", group: .yourOtherApps, kind: .account, state: state)
        }
        let row = source("google_calendar", .connected)
        let open = source("google_docs", .available)
        #expect(LiveFirstRunHost.Step.connected(read: false, sources: []) == nil)
        #expect(LiveFirstRunHost.Step.connected(read: false, sources: [row]) == nil)
        #expect(LiveFirstRunHost.Step.connected(read: true, sources: []) == false)
        #expect(LiveFirstRunHost.Step.connected(read: true, sources: [open]) == false)
        #expect(LiveFirstRunHost.Step.connected(read: true, sources: [open, row]) == true)
    }

    @Test("a first-run person goes questions, privacy, connect, the rest of the questions, getting ready, tease, paywall; the paywall ends the run")
    func steps() {
        #expect(LiveFirstRunHost.Step.allCases == [.questions, .privacy, .connect, .questionsRest, .gettingReady, .tease, .paywall])
        #expect(LiveFirstRunHost.Step.next(after: .questions) == .privacy)
        #expect(LiveFirstRunHost.Step.next(after: .privacy) == .connect, "F55: connect follows privacy")
        #expect(LiveFirstRunHost.Step.next(after: .connect) == .questionsRest, "change 44: the questions go on after connect")
        #expect(LiveFirstRunHost.Step.next(after: .questionsRest) == .gettingReady)
        #expect(LiveFirstRunHost.Step.next(after: .gettingReady) == .tease)
        #expect(LiveFirstRunHost.Step.next(after: .tease) == .paywall)
        #expect(LiveFirstRunHost.Step.next(after: .paywall) == nil)
        #expect(LiveFirstRunHost.next(after: .questions) == .privacy)
        #expect(LiveFirstRunHost.next(after: .privacy) == .connect)
        #expect(LiveFirstRunHost.next(after: .paywall) == nil)
    }

    @Test("the paywall step shows the paywall only when the server says it is due; otherwise it ends the run")
    func paywallBySwitch() {
        // after the tease the run reaches the paywall step
        #expect(LiveFirstRunHost.Step.next(after: .tease) == .paywall)
        // not due (no plan required, already paid, or the server couldn't say in time): the step ends the run
        #expect(LiveFirstRunHost.endsRun(at: .paywall, paywallShown: false))
        #expect(LiveFirstRunHost.PaywallStep.choose(due: false) == .ends)
        // a relaunch after the tease resumes on the paywall step, which ends it too
        #expect(LiveFirstRunHost.endsRun(at: LiveFirstRunHost.Step.afterTease(connected: true), paywallShown: false))
        #expect(LiveFirstRunHost.endsRun(
            at: LiveFirstRunHost.Step.resumeStep(kept: "paywall", derived: .questionsRest, teaseHeard: true, connected: nil),
            paywallShown: false
        ))
        // due: the paywall shows and the run goes on from it
        #expect(!LiveFirstRunHost.endsRun(at: .paywall, paywallShown: true))
        #expect(LiveFirstRunHost.PaywallStep.choose(due: true) == .page)
        // not asked yet (a relaunch that resumed here): the server is asked first, nothing is shown or ended meanwhile
        #expect(LiveFirstRunHost.PaywallStep.choose(due: nil) == .asking)
        // no other step ends the run, whatever the switch says
        for step in LiveFirstRunHost.Step.allCases where step != .paywall {
            #expect(!LiveFirstRunHost.endsRun(at: step, paywallShown: false), "\(step)")
            #expect(!LiveFirstRunHost.endsRun(at: step, paywallShown: true), "\(step)")
        }
    }

    @Test("source: the host's paywall is the person's live one, and nothing in the app decides the paywall at build time")
    func paywallIsLive() throws {
        let app = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Retrospect")
        let host = try String(contentsOf: app.appendingPathComponent("Features/FirstRun/LiveFirstRunHost.swift"), encoding: .utf8)
        #expect(host.contains("platform.person?.paywall"))
        #expect(host.contains(".paywallDue()"))
        #expect(!host.contains("FixedPricePaywall") && !host.contains("SamplePaywall"))
        let seam = try String(contentsOf: app.appendingPathComponent("Platform/Flows/Paywall.swift"), encoding: .utf8)
        #expect(!seam.contains("paywallInFirstRun"))
    }

    @Test("the paywall's mini-player line: the ready episode's title and length, else plain words with a 10-second progress")
    func paywallTease() {
        let ready = LiveFirstRunHost.paywallTease(title: "the week you started", durationSeconds: 200)
        #expect(ready.title == "the week you started")
        #expect(abs(ready.progress - 0.05) < 0.0001)
        let plain = LiveFirstRunHost.paywallTease(title: nil, durationSeconds: nil)
        #expect(plain.title == "your first episode")
        #expect(abs(plain.progress - 0.1) < 0.0001)
    }

    @Test("the tease-heard marker goes on a real store, best effort, and reads back")
    func teaseHeardMarks() async throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let flags = Store.PersonFlags(database: database)
        #expect(await flags.teaseHeard() == false)
        #expect(await flags.markTeaseHeard())
        #expect(await flags.teaseHeard() == true)
    }

    @Test("the second live answer hands on to privacy with the seam still open; the last one finishes it and goes on to getting ready")
    func lastAnswerHandsOnToPrivacy() async throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let outbox = Store.Outbox(database: database, log: Platform.Log.Recorder())
        let seam = LiveFirstRunData(outbox: outbox, setAccess: { _ in })
        defer { seam.stop() }
        await seam.open()
        let parts = QuestionsModel.parts(of: seam.questions)
        for question in parts.first.dropLast() {
            #expect(await seam.answer(question.key, text: "a kept answer.", given: .typed) == .saved)
        }
        let model = QuestionsModel(data: seam, part: .first, kept: seam.kept)
        var step: LiveFirstRunHost.Step? = .questions
        model.onDone = { step = LiveFirstRunHost.next(after: .questions) }
        await model.send("the second answer.")
        #expect(!seam.completeQueued, "more questions follow connect")
        #expect(step == .privacy)

        // after connect: the rest, whose last answer queues the completion
        for question in parts.rest.dropLast() {
            #expect(await seam.answer(question.key, text: "a kept answer.", given: .typed) == .saved)
        }
        let rest = QuestionsModel(data: seam, part: .rest, kept: seam.kept)
        var after: LiveFirstRunHost.Step? = .questionsRest
        rest.onDone = { after = LiveFirstRunHost.next(after: .questionsRest) }
        await rest.send("the last answer.")
        #expect(seam.completeQueued)
        #expect(after == .gettingReady)

        var done = 0
        let privacy = PrivacyModel(readAloud: TimedReadAloud(clock: TestClock()), onAdvance: {
            step = LiveFirstRunHost.next(after: .privacy)
            if step == nil {
                done += 1
            }
        }, onBack: {})
        #expect(done == 0)
        privacy.next()
        #expect(step == .connect, "privacy hands on to connect")
        #expect(done == 0)
    }

    @Test("every answer kept reopens on the rest's page, which hands straight on to getting ready; back from privacy opens question two without handing on")
    func keptAnswersResumeAndBack() async throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let outbox = Store.Outbox(database: database, log: Platform.Log.Recorder())
        let seam = LiveFirstRunData(outbox: outbox, setAccess: { _ in })
        await seam.open()
        for question in seam.questions {
            #expect(await seam.answer(question.key, text: "a kept answer.", given: .typed) == .saved)
        }
        await seam.finishQuestions()
        seam.stop()

        let reopened = LiveFirstRunData(outbox: outbox, setAccess: { _ in })
        defer { reopened.stop() }
        await reopened.open()
        // F263: without a connected source the relaunch opens connect, never the rest or getting ready
        #expect(LiveFirstRunHost.Step.startStep(
            teaseHeard: false, questions: reopened.questions, answered: reopened.answeredKeys, connected: false
        ) == .connect)
        var step: LiveFirstRunHost.Step? = LiveFirstRunHost.Step.startStep(
            teaseHeard: false, questions: reopened.questions, answered: reopened.answeredKeys, connected: true
        )
        #expect(step == .questionsRest, "privacy and connect are never shown again once a later question is answered and a source is connected")
        let resumed = QuestionsModel(data: reopened, part: .rest, kept: reopened.kept, seamFinished: reopened.completeQueued)
        resumed.onDone = { step = LiveFirstRunHost.next(after: .questionsRest) }
        await resumed.appear()
        #expect(step == .gettingReady)
        #expect(reopened.kept == seam.kept)

        var handedOn = false
        let back = QuestionsModel(data: reopened, part: .first, kept: reopened.kept, cameBack: true, seamFinished: reopened.completeQueued)
        back.onDone = { handedOn = true }
        await back.appear()
        #expect(back.question?.key == QuestionsModel.parts(of: reopened.questions).first.last?.key)
        #expect(back.draft == "a kept answer.")
        #expect(!handedOn)
        back.disappear()
    }

    @Test(
        "what the host shows: no seam (the store couldn't be opened) is the store-failed page; a seam still reading is the canvas; a loaded one the questions"
    )
    func content() async throws {
        #expect(LiveFirstRunHost.Content.choose(seam: nil) == .storeFailed)
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let outbox = Store.Outbox(database: database, log: Platform.Log.Recorder())
        let seam = LiveFirstRunData(outbox: outbox, setAccess: { _ in })
        #expect(LiveFirstRunHost.Content.choose(seam: seam) == .loading)
        await seam.open()
        #expect(LiveFirstRunHost.Content.choose(seam: seam) == .questions)
        // the environment's seam goes with the store: after sign-out the host would show the retry page, not a stale page
        let environment = Platform.AppEnvironment.preview(openDatabase: { _ in database })
        await environment.sessionDidChange(to: "user-a").value
        #expect(LiveFirstRunHost.Content.choose(seam: environment.firstRun) != .storeFailed)
        await environment.sessionWillChange().value
        #expect(LiveFirstRunHost.Content.choose(seam: environment.firstRun) == .storeFailed)
    }

    @Test(
        "a failed read of the kept answers is not 'no answers': the host shows the retry page, never question 1, and a retry that succeeds resumes after the saved answers"
    )
    func failedReadThenRetryResumes() async throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let outbox = Store.Outbox(database: database, log: Platform.Log.Recorder())
        let seam = LiveFirstRunData(outbox: outbox, setAccess: { _ in })
        await seam.open()
        #expect(await seam.answer(.namePlace, text: "sam.", given: .typed) == .saved)
        #expect(await seam.answer(.workingOn, text: "the seed is raised.", given: .typed) == .saved)

        let again = LiveFirstRunData(outbox: outbox, setAccess: { _ in })
        try await database.writer.write { try $0.execute(sql: "ALTER TABLE first_run_answers RENAME TO first_run_answers_away") }
        await again.open()
        #expect(LiveFirstRunHost.Content.choose(seam: again) == .readFailed)
        #expect(!again.isLoaded && again.readFailed)

        try await database.writer.write { try $0.execute(sql: "ALTER TABLE first_run_answers_away RENAME TO first_run_answers") }
        await again.open()
        #expect(LiveFirstRunHost.Content.choose(seam: again) == .questions)
        #expect(again.answeredKeys == [.namePlace, .workingOn])
        #expect(QuestionsModel(data: again, kept: again.kept).question?.key == .onYourMind)
    }

    @Test("the seam is opened once, by the environment with the store: the host waits on it and opens nothing, so a late second read can't land over an answer")
    func environmentOpensTheSeamOnce() async throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let environment = Platform.AppEnvironment.preview(openDatabase: { _ in database })
        await environment.sessionDidChange(to: "user-a").value
        let seam = try #require(environment.firstRun)
        // nothing but the environment has touched the seam, and the host's loading branch has nothing to await
        #expect(LiveFirstRunHost.Content.choose(seam: seam) != .storeFailed)
        try await settle { seam.isLoaded }
        #expect(LiveFirstRunHost.Content.choose(seam: seam) == .questions)
        #expect(await seam.answer(.namePlace, text: "sam.", given: .typed) == .saved)
        #expect(seam.kept[.namePlace] == "sam.")
        #expect(seam.answeredKeys == [.namePlace], "the one open read landed before the answer; nothing re-reads after it")
        await environment.sessionWillChange().value
    }

    #if DEBUG
    @Test("the host's steps are the plan's screens after 'begin', in the plan's order, restricted to the steps built live")
    func stepsFollowThePlan() {
        let built = Set(LiveFirstRunHost.Step.allCases.map(\.rawValue))
        // the plan, walked from "you're in" along forward edges, keeping only the live steps
        var walked: [String] = []
        var at = FirstRunScreen.youreIn
        while let next = FlowPlan.edges.first(where: { $0.from == at && !$0.event.hasPrefix("back") && !$0.event.hasSuffix("Back") }) {
            at = next.to
            if built.contains(at.rawValue) {
                walked.append(at.rawValue)
            }
            if at == .firstHome {
                break
            }
        }
        #expect(walked == LiveFirstRunHost.Step.allCases.map(\.rawValue))
        #expect(FlowPlan.edges.contains { $0.from == .youreIn && $0.event == "begin" && $0.to == .questions }, "begin leads to the questions")
    }
    #endif

    @Test("the flags: begin starts the first run, leaving it marks it done; each is read back; unreadable is nil")
    func flags() async throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let flags = Store.PersonFlags(database: database)
        #expect(await flags.firstRun() == Store.PersonFlags.FirstRun(started: false, done: false))

        #expect(await flags.markFirstRunStarted())
        #expect(await flags.firstRun() == Store.PersonFlags.FirstRun(started: true, done: false))
        #expect(await flags.markFirstRunDone())
        #expect(await flags.firstRun() == Store.PersonFlags.FirstRun(started: true, done: true))

        await flags.close()
        #expect(await flags.firstRun() == nil)
        #expect(await flags.markFirstRunDone() == false)
    }

    @Test("sign-out mid-flow leaves nothing for the next sign-in: the flags and the kept answers are gone, the first run starts over")
    func signOutMidFlowLeavesNothing() async throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let environment = Platform.AppEnvironment.preview(openDatabase: { _ in database })
        await environment.sessionDidChange(to: "user-a").value
        let flags = try #require(environment.personFlags)
        #expect(await environment.markYoureInSeen())
        #expect(await flags.markFirstRunStarted())
        let seam = try #require(environment.firstRun)
        try await settle { seam.isLoaded }
        #expect(await seam.answer(.namePlace, text: "sam.", given: .typed) == .saved)

        let clock = TestClock()
        var advances = 0
        let privacy = PrivacyModel(readAloud: TimedReadAloud(clock: clock), onAdvance: { advances += 1 }, onBack: {})
        let run = Task { await privacy.run() }
        defer { run.cancel() }
        try await settle { clock.pendingSleeps == 1 }
        await environment.sessionWillChange().value
        // The root unmounts the page, whose onDisappear stops the timer.
        privacy.pageLeft()
        clock.advance(by: .seconds(8))
        await run.value
        #expect(advances == 0)
        await environment.sessionDidChange(to: "user-a").value

        #expect(await environment.personFlags?.firstRun() == Store.PersonFlags.FirstRun(started: false, done: false))
        #expect(await environment.youreInSeen() == false)
        let next = try #require(environment.firstRun)
        try await settle { next.isLoaded }
        #expect(next.answeredKeys.isEmpty, "B (or A again after Log Out) starts at Q1")
    }

    @Test("a relaunch resumes: the flags and the kept answers come back for the same person, so the host opens past them")
    func relaunchResumes() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("host-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let open: @Sendable (String) throws -> Store.LocalDatabase = { try Store.LocalDatabase.onDisk(ownerUserID: $0, directory: directory) }
        let first = Platform.AppEnvironment.preview(openDatabase: open)
        await first.sessionDidChange(to: "user-a").value
        _ = await first.markYoureInSeen()
        _ = await first.personFlags?.markFirstRunStarted()
        let seam = try #require(first.firstRun)
        try await settle { seam.isLoaded }
        _ = await seam.answer(.namePlace, text: "sam.", given: .typed)
        _ = await seam.answer(.workingOn, text: "the seed is raised.", given: .typed)
        await first.closeStore(erasing: false) // the app dies: nothing erased

        let relaunched = Platform.AppEnvironment.preview(openDatabase: open)
        await relaunched.sessionDidChange(to: "user-a").value
        let again = try #require(relaunched.firstRun)
        try await settle { again.isLoaded }

        #expect(await relaunched.personFlags?.firstRun() == Store.PersonFlags.FirstRun(started: true, done: false))
        #expect(again.answeredKeys == [.namePlace, .workingOn])
        #expect(again.kept[.namePlace] == "sam.")
        // the page the host builds opens on the third question
        #expect(QuestionsModel(data: again, kept: again.kept).question?.key == .onYourMind)
        await relaunched.closeStore(erasing: false)
    }

    @Test("F263: every step past connect needs a connected source, and the only way there from the start runs through connect")
    func pastConnectNeedsASource() throws {
        #expect(!LiveFirstRunHost.Step.questions.needsConnectedSource)
        #expect(!LiveFirstRunHost.Step.privacy.needsConnectedSource)
        #expect(!LiveFirstRunHost.Step.connect.needsConnectedSource)
        for step in [LiveFirstRunHost.Step.questionsRest, .gettingReady, .tease, .paywall] {
            #expect(step.needsConnectedSource)
        }
        var step = LiveFirstRunHost.Step.questions
        var seen: [LiveFirstRunHost.Step] = [step]
        while let next = LiveFirstRunHost.next(after: step) {
            seen.append(next)
            step = next
        }
        let connectAt = seen.firstIndex(of: .connect)
        let firstNeeding = seen.firstIndex { $0.needsConnectedSource }
        #expect(try connectAt != nil && firstNeeding != nil && #require(connectAt) + 1 == #require(firstNeeding))
    }

    // MARK: B20: resume exactly where you were

    @Test("B20: the kept page wins over the page worked out from the answers, so coming back from Google's sign-in never restarts at question 1")
    func resumesOnTheKeptStep() {
        typealias Step = LiveFirstRunHost.Step
        let core = Flows.FirstRunQuestion.core
        let firstHalf = Set(QuestionsModel.parts(of: core).first.map(\.key))
        // his phone, 16 Nov: on connect with the first half answered. The answers alone say "privacy" (the page before);
        // the kept page says connect
        let derived = Step.startStep(teaseHeard: false, questions: core, answered: firstHalf, connected: true)
        #expect(derived == .privacy)
        #expect(Step.resumeStep(kept: "connect", derived: derived, teaseHeard: false, connected: true) == .connect)
        #expect(Step.resumeStep(kept: "connect", derived: derived, teaseHeard: false, connected: false) == .connect)
        #expect(Step.resumeStep(kept: "connect", derived: derived, teaseHeard: nil, connected: nil) == .connect)
        // every page resumes as itself; the tease is rebuilt from getting ready
        for step in Step.allCases where step != .tease {
            #expect(Step.resumeStep(kept: step.rawValue, derived: .privacy, teaseHeard: false, connected: true) == step)
        }
        #expect(Step.resumeStep(kept: "tease", derived: .questionsRest, teaseHeard: false, connected: true) == .gettingReady)
    }

    @Test("B20: nothing kept, or a name that is no step, falls back to the answers; an open first-half question, a heard tease and F263 still win")
    func theKeptStepNeverSkipsARule() {
        typealias Step = LiveFirstRunHost.Step
        #expect(Step.resumeStep(kept: nil, derived: .privacy, teaseHeard: false, connected: true) == .privacy)
        #expect(Step.resumeStep(kept: "not-a-step", derived: .questionsRest, teaseHeard: false, connected: true) == .questionsRest)
        // a first-half question is open again (a refused answer): its page, whatever was kept
        #expect(Step.resumeStep(kept: "gettingReady", derived: .questions, teaseHeard: false, connected: true) == .questions)
        // the tease was heard: the paywall (or connect when the read shows no source), as before
        #expect(Step.resumeStep(kept: "connect", derived: .privacy, teaseHeard: true, connected: true) == .paywall)
        #expect(Step.resumeStep(kept: "paywall", derived: .privacy, teaseHeard: true, connected: false) == .connect)
        // F263: past connect needs a source when the read says there is none; "couldn't tell" trusts the kept page
        #expect(Step.resumeStep(kept: "questionsRest", derived: .connect, teaseHeard: false, connected: false) == .connect)
        #expect(Step.resumeStep(kept: "gettingReady", derived: .connect, teaseHeard: false, connected: false) == .connect)
        #expect(Step.resumeStep(kept: "questionsRest", derived: .connect, teaseHeard: false, connected: nil) == .questionsRest)
    }

    @Test("B20: the page is kept in the person's own store: the newest replaces the last, it reads back after a relaunch, and a closed store keeps nothing")
    func theStepIsKeptPerPerson() async throws {
        let database = try Store.LocalDatabase.inMemory(ownerUserID: "user-a")
        let flags = Store.PersonFlags(database: database)
        #expect(await flags.firstRunStep() == nil)
        #expect(await flags.keepFirstRunStep(LiveFirstRunHost.Step.privacy.rawValue))
        #expect(await flags.keepFirstRunStep(LiveFirstRunHost.Step.connect.rawValue))
        #expect(await flags.firstRunStep() == "connect")
        // a relaunch: a new flags object on the same store
        #expect(await Store.PersonFlags(database: database).firstRunStep() == "connect")
        // another person's store has none
        let other = try Store.PersonFlags(database: Store.LocalDatabase.inMemory(ownerUserID: "user-b"))
        #expect(await other.firstRunStep() == nil)
        await flags.close()
        #expect(await flags.firstRunStep() == nil)
        #expect(await flags.keepFirstRunStep("paywall") == false)
    }

    @Test("B20: a page's back chevron takes presses only once the page has settled, so a burst of presses stops at the page it reaches")
    func backArmsAfterThePageSettles() {
        #expect(RFlowTopRow.takesPress(hasBack: true, armed: false) == false)
        #expect(RFlowTopRow.takesPress(hasBack: true, armed: true))
        #expect(RFlowTopRow.takesPress(hasBack: false, armed: true) == false)
        // five presses a second (rec-1420, 2:22) are 200 ms apart: at least two of them fall inside the wait
        #expect(RFlowTopRow.backArmsAfter >= .milliseconds(400))
    }
}
