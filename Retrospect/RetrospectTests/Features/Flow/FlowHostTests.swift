import AuthenticationServices
import Foundation
@testable import Retrospect
import Testing

/// FLOW.host: the sample flow through the real screens' own models (PI0, PI1/PI2, ON-3–9) on their samples:
/// a sample sign-in moves on exactly once with no Apple sheet and no backend, the tear and "begin" reach the
/// questions, every step resumes after a relaunch with the answers kept (decision 9), `-FlowStart` keeps
/// nothing, "begin" opens privacy and its agreement opens the questions (App Review 5.1.2(i)), and the questions
/// hand on to connect (FLOW.edges).
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct FlowHostTests {
    /// The samples' short pretend waits end at once; long ones (the tear's 8 s give-up timer) really wait, so
    /// the sample's answer always wins the race, as it does in the app.
    private let noWait: SampleFlowModel.Sleep = { duration in
        if duration >= .seconds(1) {
            try? await Task.sleep(for: duration)
        }
    }

    /// The model as the host keeps it: built, then started once on screen.
    private func flow(_ store: MemoryFlowStore, start: FlowStep? = nil) -> SampleFlowModel {
        let model = SampleFlowModel(store: store, start: start, sleep: noWait, clock: FlowImmediateClock())
        model.started()
        return model
    }

    @Test("a model SwiftUI builds and drops writes nothing; the kept one saves its start once")
    func onlyTheKeptModelWrites() {
        let kept = SampleFlowSaved(step: .questions, answers: ["name.place": "sam."])
        let store = MemoryFlowStore(kept)
        _ = SampleFlowModel(store: store, start: .splash, sleep: noWait, clock: FlowImmediateClock())
        #expect(store.saved == kept)
        #expect(store.saves == 0)

        let model = SampleFlowModel(store: store, start: .splash, sleep: noWait, clock: FlowImmediateClock())
        model.started()
        model.started()
        #expect(store.saves == 1)
        #expect(store.saved == SampleFlowSaved(step: .splash))
    }

    // MARK: Sign-in

    @Test("a tap on sign-in signs in a sample person and moves the flow on exactly once")
    func sampleSignInOnce() async {
        let store = MemoryFlowStore()
        let model = flow(store)
        #expect(model.step == .splash)
        let savesBefore = store.saves
        // the sample tap the screen plays (no Apple sheet, no backend), twice
        await model.signIn.appleFinished(.failure(SampleTap()))
        await model.signIn.appleFinished(.failure(SampleTap()))
        #expect(model.step == .inviteGate)
        #expect(store.saves == savesBefore + 1)
        #expect(store.saved?.step == .inviteGate)
    }

    // MARK: The whole walk

    @Test("splash → code → tear → you're in → begin → privacy → i agree → the questions, through the screens' own models")
    func walksToTheQuestions() async {
        let store = MemoryFlowStore()
        let model = flow(store)
        await model.signIn.appleFinished(.failure(SampleTap()))
        #expect(model.invite.phase == .typed)

        // any whole code prints the ticket in the flow
        model.invite.setCode("BATR4DX9M2QK7")
        await model.invite.submitTyped()
        #expect(model.invite.phase == .ready)

        await model.invite.commitTear()
        #expect(model.invite.phase == .youreIn)
        // the model follows the page's phase itself (no view in this test)
        await settle { model.step == .youreIn }
        #expect(model.step == .youreIn)

        // 5.1.2(i): the agreement comes before the first question
        model.invite.begin()
        #expect(model.step == .privacy)
        #expect(store.saved?.step == .privacy)
        let privacy = model.makePrivacy(clock: FlowImmediateClock())
        #expect(!privacy.hasBack, "the run's first page has no way back")
        privacy.notNow()
        #expect(model.step == .privacy, "not now stays on the page")
        privacy.agree()
        #expect(model.step == .questions)
        #expect(store.saved?.step == .questions)
    }

    /// Lets the main actor run queued work until `done` holds (bounded, never a sleep).
    private func settle(_ done: () -> Bool) async {
        for _ in 0 ..< 200 where !done() {
            await Task.yield()
        }
    }

    @Test("the tear hands off with no view: the phase change alone moves the flow to 'you're in'")
    func tearHandOffWiredInTheModel() async {
        let model = flow(MemoryFlowStore(), start: .inviteGate)
        model.invite.setCode("BATR4DX9M2QK7")
        await model.invite.submitTyped()
        await settle { model.step != .inviteGate }
        #expect(model.step == .inviteGate) // printed and ready: not torn yet
        await model.invite.commitTear()
        await settle { model.step == .youreIn }
        #expect(model.step == .youreIn)
    }

    @Test("the gate hands on only once the stub has come away")
    func tearOnlyMovesFromTheGate() {
        let model = flow(MemoryFlowStore(), start: .inviteGate)
        for phase: InviteModel.Phase in [.typed, .printing, .ready, .sealing, .refused(.used)] {
            model.inviteMoved(to: phase)
            #expect(model.step == .inviteGate, "\(phase)")
        }
        model.inviteMoved(to: .torn)
        #expect(model.step == .youreIn)
    }

    @Test("outside the flow the sample invite still takes only the fixture code")
    func fixtureCodeOutsideTheFlow() async {
        let source = SampleInviteSource(sleep: noWait)
        #expect(await source.type(code: "BATR4DX9M2QK7") == .refused(nil, .invalid))
        #expect(await source.type(code: SampleInvite.code) == .printing(SampleInvite.face))
    }

    // MARK: SI.gate.b

    @Test("the typed gate wears the sample header before the check; the code still prints, the edge is unchanged")
    func typedGateHeader() async {
        let model = flow(MemoryFlowStore(), start: .inviteGate)
        #expect(model.invite.phase == .typed)
        #expect(model.invite.face == SampleInvite.face)
        #expect(model.invite.waitlistPlace == .foot)
        model.invite.setCode(SampleInvite.code)
        await model.invite.submitTyped()
        #expect(model.invite.phase == .ready)
        #expect(model.step == .inviteGate)
    }

    // MARK: Resume (decision 9)

    @Test("a relaunch lands on the exact step it left")
    func resumesEachStep() {
        for step in FlowStep.allCases {
            let store = MemoryFlowStore()
            _ = flow(store, start: step)
            #expect(flow(store).step == step, "\(step)")
        }
    }

    @Test("a relaunch after the tear is at 'you're in', shown still, and begin goes on")
    func resumeAfterTheTear() {
        let store = MemoryFlowStore(SampleFlowSaved(step: .youreIn))
        let model = flow(store)
        #expect(model.invite.phase == .youreIn)
        #expect(model.invite.youreIn?.animate == false)
        // the ticket comes back whole: who it's from and its number on the face, the code on the stub
        #expect(model.invite.face == SampleInvite.face)
        #expect(model.invite.printedCode == SampleInvite.code)
        #expect(model.invite.beginVisible)
        model.invite.begin()
        #expect(model.step == .privacy)
    }

    @Test("answers are kept on the flow model and across a relaunch; back shows them; resume asks the next one")
    func answersKept() async {
        let store = MemoryFlowStore(SampleFlowSaved(step: .questions))
        let first = flow(store)
        let page = QuestionsModel(data: first.firstRun, kept: first.answers)
        page.onAnswered = { key, words in first.answered(key, words: words) }
        await page.send("sam, in london.")
        #expect(first.answers == [.namePlace: "sam, in london."])
        #expect(page.question?.key == .workingOn)

        // relaunch: a new model on the same store, a new page on a fresh seam
        let again = flow(store)
        #expect(again.step == .questions)
        #expect(again.answers == [.namePlace: "sam, in london."])
        let resumed = QuestionsModel(data: again.firstRun, kept: again.answers)
        #expect(resumed.question?.key == .workingOn)
        // an unanswered question opens empty (only an all-answered page opens with words in the composer)
        #expect(resumed.draft.isEmpty)
        resumed.back()
        #expect(resumed.question?.key == .namePlace)
        #expect(resumed.answer == "sam, in london.")
        #expect(resumed.draft == "sam, in london.")
    }

    @Test("a saved key the app doesn't know is dropped, never asked")
    func unknownKeyDropped() {
        let store = MemoryFlowStore(SampleFlowSaved(step: .questions, answers: ["no.such.key": "x", "people": "priya."]))
        #expect(flow(store).answers == [.people: "priya."])
    }

    @Test("-FlowStart starts there with nothing kept")
    func flowStartKeepsNothing() {
        let store = MemoryFlowStore(SampleFlowSaved(step: .questions, answers: ["name.place": "sam."]))
        let model = flow(store, start: .splash)
        #expect(model.step == .splash)
        #expect(model.answers.isEmpty)
        #expect(store.saved == SampleFlowSaved(step: .splash))
    }

    // MARK: The end

    @Test("privacy's i agree opens the questions; the second question hands on to connect; connect to the rest of the questions; the last answer to getting ready")
    func privacyToQuestionsToConnect() async {
        let store = MemoryFlowStore(SampleFlowSaved(step: .privacy))
        let model = flow(store)
        // Retro reading to the end moves nothing (F53); only i agree goes on to the questions
        let privacy = model.makePrivacy(clock: FlowImmediateClock())
        await privacy.run()
        #expect(!privacy.hasLeft)
        #expect(model.step == .privacy)
        privacy.agree()
        #expect(privacy.hasLeft)
        #expect(model.step == .questions)
        #expect(store.saved?.step == .questions)

        let page = QuestionsModel(data: model.firstRun, part: .first, kept: model.answers)
        page.onAnswered = { key, words in model.answered(key, words: words) }
        var done = 0
        page.onDone = {
            done += 1
            model.send(.questionsDone)
        }
        for question in page.questions {
            await page.send("an answer for \(question.key.rawValue).")
        }
        #expect(done == 1)
        #expect(page.isFinished)
        // the first half hands on to connect, and that is not the end of the walk
        #expect(model.step == .connect)
        #expect(store.saved?.step == .connect)
        #expect(model.answers.count == page.questions.count)
        #expect(model.isAtEnd == false)

        // change 44: connect hands on to the rest of the questions, on a new page that starts at question three
        #expect(page.questions.count == 2)
        #expect(model.questionsFinished == false)
        #expect(model.firstRun.finishCount == 0)
        model.send(.connectDone)
        #expect(model.step == .questionsRest)
        #expect(store.saved?.step == .questionsRest)
        let rest = QuestionsModel(data: model.firstRun, part: .rest, kept: model.answers, seamFinished: model.questionsFinished)
        rest.onAnswered = { key, words in model.answered(key, words: words) }
        rest.onBack = { model.send(.back) }
        rest.onDone = { model.send(.questionsDone) }
        #expect(rest.question?.key == .onYourMind)
        #expect(rest.stepLabel == "step 3 of 5")
        for question in rest.questions {
            await rest.send("an answer for \(question.key.rawValue).")
        }
        #expect(model.step == .gettingReady)
        #expect(model.questionsFinished)
        #expect(model.firstRun.finishCount == 1)
        #expect(model.answers.count == 5)
    }

    @Test("back walks the same road: question three to connect, connect to question two; forward again lands on question three's page")
    func backAcrossTheMiddle() {
        let store = MemoryFlowStore()
        let model = flow(store, start: .questionsRest)
        let rest = QuestionsModel(data: model.firstRun, part: .rest, kept: model.answers)
        rest.onBack = { model.send(.back) }
        #expect(rest.canGoBack)
        rest.back()
        #expect(model.step == .connect)
        // only the first half is ever opened by a back
        #expect(model.cameBack == false)
        model.send(.connectBack)
        #expect(model.step == .questions)
        #expect(model.cameBack)
        #expect(store.saved?.cameBack == true)
        // the first half never leaves backwards: no way back to privacy
        model.send(.back)
        model.send(.connectBack)
        #expect(model.step == .questions)
        model.send(.questionsDone)
        #expect(model.step == .connect)
        #expect(model.cameBack == false)
        model.send(.connectDone)
        #expect(model.step == .questionsRest)
        // a relaunch there comes back there, after the tear
        let again = flow(store)
        #expect(again.step == .questionsRest)
        #expect(again.invite.phase == .youreIn)
    }

    @Test("privacy: no way back and not now moves nothing; i agree moves on to the questions; connect's back returns to the questions, never to privacy")
    func privacyMoves() {
        let model = flow(MemoryFlowStore(), start: .privacy)
        let visit = model.makePrivacy(clock: FlowImmediateClock())
        #expect(!visit.hasBack)
        visit.back()
        model.send(.back)
        visit.notNow()
        #expect(!visit.hasLeft)
        #expect(visit.hasDeclined)
        #expect(model.step == .privacy)
        visit.agree()
        #expect(visit.hasLeft)
        #expect(model.step == .questions)
        // a left page never fires again
        visit.agree()
        #expect(model.step == .questions)

        model.send(.questionsDone)
        #expect(model.step == .connect)
        model.send(.connectBack)
        #expect(model.step == .questions)
    }

    // MARK: The end of what's built

    @Test("the whole first run is joined: no hand-off ends the walk early, and a stale saved end is dropped")
    func noEndLeft() {
        // every planned hand-off now has a row: the pill never shows on the walk
        let model = flow(MemoryFlowStore(), start: .paywall)
        model.send(.subscribed)
        #expect(model.step == .firstHome)
        #expect(model.endedAt == nil)
        // an end saved by an older build (the paywall before first home joined) is dropped on launch
        let store = MemoryFlowStore(SampleFlowSaved(step: .paywall, endedAt: .paywall))
        #expect(flow(store).isAtEnd == false)
    }

    @Test("starting over is a fresh splash with nothing kept")
    func startOver() {
        let store = MemoryFlowStore()
        let model = flow(store, start: .firstHome)
        model.answered(.namePlace, words: "sam.")
        let fresh = model.startedOver()
        #expect(fresh.step == .splash)
        #expect(fresh.answers.isEmpty)
        #expect(fresh.isAtEnd == false)
        #expect(store.saved == SampleFlowSaved(step: .splash))
    }

    // MARK: The tease (J2)

    @Test("the tease plays on its own from 0:00 and its end collapses it into the paywall")
    func teasePlaysAndEnds() async {
        let model = flow(MemoryFlowStore(), start: .gettingReady)
        model.send(.episodeReady)
        #expect(model.step == .tease)
        let sheet = model.teaseSheet()
        #expect(model.teaseSheet() === sheet)
        // it rises playing, from 0:00
        #expect(sheet.state == .playing)
        #expect(sheet.playback.position == 0)
        // its end, without racing 40 beats against a bounded settle
        sheet.playback.seek(to: 10)
        await settle { model.step == .paywall }
        #expect(sheet.state == .ended)
        #expect(model.step == .paywall)
        #expect(model.sheetCoversPage == false)
        #expect(model.isAtEnd == false)
    }

    // MARK: The paywall (J3a)

    @Test("the paywall: either dummy price hands on once (nothing charged) to first home")
    func paywallChoosesAndEnds() async {
        for choice: PaywallModel.Choice in [.yearly, .monthly] {
            let model = flow(MemoryFlowStore(), start: .paywall)
            let page = model.makePaywall()
            await page.load()
            #expect(page.offer != nil)
            await page.choose(choice)
            #expect(page.phase == .left(choice))
            #expect(model.step == .firstHome)
            #expect(model.arrivedHome)
            #expect(model.endedAt == nil)
            // a second tap after leaving does nothing
            await page.choose(.yearly)
            #expect(page.phase == .left(choice))
        }
    }

    // MARK: First home (J3b)

    @Test("first home: the sample's recap; its card plays the tease from 0:00; the card pops only on arrival")
    func firstHomeFromTheWalk() {
        let store = MemoryFlowStore(SampleFlowSaved(step: .paywall, answers: ["name.place": "sam, in london. and more."]))
        let model = flow(store)
        model.send(.subscribed)
        #expect(model.step == .firstHome)
        #expect(model.arrivedHome)
        let recap = SetupRecap.paper
        #expect(model.firstHomeRecap == recap)
        var collapsed = 0
        let player = model.makeFirstEpisodePlayer { collapsed += 1 }
        #expect(player.state == .playing)
        #expect(player.playback.position == 0)
        player.collapse()
        #expect(collapsed == 1)
        // a relaunch at first home comes back to it, recap kept, without the arrival pop
        let again = flow(store)
        #expect(again.step == .firstHome)
        #expect(again.arrivedHome == false)
        #expect(again.firstHomeRecap == recap)
    }

    @Test("first home is the end of the first run: nothing moves it, and it never shows the start-over pill")
    func firstHomeIsTheEnd() {
        let model = flow(MemoryFlowStore(), start: .firstHome)
        for event in FlowEvent.allCases {
            model.send(event)
        }
        #expect(model.step == .firstHome)
        #expect(model.isAtEnd == false)
    }

    @Test("no way back from the paywall, and a relaunch there comes back to it with the answers kept")
    func paywallNoBackAndResumes() {
        let store = MemoryFlowStore(SampleFlowSaved(step: .paywall, answers: ["name.place": "sam."]))
        let model = flow(store)
        #expect(model.step == .paywall)
        #expect(model.answers == [.namePlace: "sam."])
        model.send(.back)
        model.send(.connectBack)
        #expect(model.step == .paywall)
    }

    @Test("while the tease is up, the sheet covers getting ready (hidden, out of touch, modal); never before or on other steps")
    func sheetCoversOnlyDuringTheTease() {
        let model = flow(MemoryFlowStore(), start: .gettingReady)
        #expect(model.sheetCoversPage == false)
        model.send(.episodeReady)
        #expect(model.sheetCoversPage)
        // the end of the tease collapses it: the paywall is uncovered
        model.send(.teaseEnded)
        #expect(model.step == .paywall)
        #expect(model.sheetCoversPage == false)
        for step in FlowStep.allCases where step != .tease {
            #expect(flow(MemoryFlowStore(), start: step).sheetCoversPage == false, "\(step)")
        }
    }

    @Test("the tease's collapse raises the paywall early, like its end (row 39, provisional default)")
    func teaseCollapseHandsOn() {
        let model = flow(MemoryFlowStore(), start: .tease)
        let sheet = model.teaseSheet()
        sheet.collapse()
        #expect(model.step == .paywall)
        #expect(model.endedAt == nil)
        // the tease stops as it hands on
        #expect(sheet.state == .paused)
        // a second tap does nothing more
        sheet.collapse()
        #expect(sheet.hasCollapsed)
    }

    @Test("a stray event with no planned hand-off never shows the pill (the invite's phase after 'you're in')")
    func strayEventIsNotTheEnd() {
        let model = flow(MemoryFlowStore(), start: .youreIn)
        model.send(.ticketTorn)
        model.send(.connectDone)
        #expect(model.endedAt == nil)
        #expect(model.isAtEnd == false)
        // a real hand-off still moves on as before
        model.send(.begin)
        #expect(model.step == .privacy)
        #expect(model.isAtEnd == false)
    }

    @Test("back from connect opens question two with its words in the composer; sent unchanged, on to connect")
    func backFromConnectKeepsTheAnswers() async throws {
        let model = flow(MemoryFlowStore(SampleFlowSaved(step: .questions)))
        let page = QuestionsModel(data: model.firstRun, part: .first, kept: model.answers)
        page.onAnswered = { key, words in model.answered(key, words: words) }
        page.onDone = { model.send(.questionsDone) }
        for question in page.questions {
            await page.send("an answer for \(question.key.rawValue).")
        }
        #expect(model.step == .connect)
        model.send(.connectBack)
        #expect(model.step == .questions)

        #expect(model.cameBack)

        // the host mounts a new questions page on the same seam with the kept words, as the host does
        let last = try #require(page.questions.last)
        #expect(last.key == .workingOn)
        #expect(model.questionsFinished == false, "the first half never finishes the seam")
        let again = QuestionsModel(
            data: model.firstRun, part: .first, kept: model.answers, cameBack: model.cameBack, seamFinished: model.questionsFinished
        )
        var done = 0
        again.onDone = {
            done += 1
            model.send(.questionsDone)
        }
        // everything is answered, yet the page stays (no bounce straight back to connect)
        await again.appear()
        #expect(done == 0)
        #expect(model.step == .questions)
        #expect(again.question?.key == last.key)
        #expect(again.answer == "an answer for \(last.key.rawValue).")
        #expect(again.draft == "an answer for \(last.key.rawValue).")
        await again.send(again.draft)
        #expect(done == 1)
        // the seam stays open: its questions finish with the rest, after connect
        #expect(model.firstRun.finishCount == 0)
        #expect(model.step == .connect)
        #expect(model.cameBack == false)

        // guard: without `cameBack` the all-answered page finishes at once (the bounce this prevents)
        let bounced = QuestionsModel(data: model.firstRun, part: .first, kept: model.answers)
        var bounces = 0
        bounced.onDone = { bounces += 1 }
        await bounced.appear()
        #expect(bounces == 1)
        #expect(bounced.draft.isEmpty)
    }

    @Test("a relaunch after back from connect keeps the questions open on the last one")
    func relaunchAfterBackKeepsTheReturn() {
        let store = MemoryFlowStore(SampleFlowSaved(step: .connect))
        let model = flow(store)
        model.send(.connectBack)
        #expect(store.saved?.cameBack == true)
        #expect(flow(store).cameBack)
        // forward again clears it
        model.send(.questionsDone)
        #expect(store.saved?.cameBack == nil)
        #expect(flow(store).cameBack == false)
    }

    @Test("started at connect, back, then every question answered on both pages: the seam is finished once, by the rest, not skipped")
    func startedAtConnectStillFinishesTheSeam() async {
        let model = flow(MemoryFlowStore(), start: .connect)
        model.send(.connectBack)
        #expect(model.step == .questions)
        #expect(model.questionsFinished == false)
        let page = QuestionsModel(
            data: model.firstRun, part: .first, kept: model.answers, cameBack: model.cameBack, seamFinished: model.questionsFinished
        )
        page.onAnswered = { key, words in model.answered(key, words: words) }
        page.onDone = { model.send(.questionsDone) }
        for question in page.questions {
            await page.send("an answer for \(question.key.rawValue).")
        }
        #expect(model.firstRun.finishCount == 0)
        #expect(model.step == .connect)
        model.send(.connectDone)
        #expect(model.step == .questionsRest)
        let rest = QuestionsModel(data: model.firstRun, part: .rest, kept: model.answers, seamFinished: model.questionsFinished)
        rest.onDone = { model.send(.questionsDone) }
        for question in rest.questions {
            await rest.send("an answer for \(question.key.rawValue).")
        }
        #expect(model.firstRun.finishCount == 1)
        #expect(model.step == .gettingReady)
    }

    @Test("a relaunch at privacy comes back to privacy, after the tear: quitting without agreeing never skips it")
    func resumeAtPrivacy() {
        let store = MemoryFlowStore(SampleFlowSaved(step: .privacy))
        let model = flow(store)
        model.makePrivacy(clock: FlowImmediateClock()).notNow()
        #expect(model.step == .privacy)
        let again = flow(store)
        #expect(again.step == .privacy)
        #expect(again.invite.phase == .youreIn)
    }

    @Test("the app's store keeps the flow under its own key and can be cleared")
    func userDefaultsStore() throws {
        let suite = "flow.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UserDefaultsFlowStore(defaults: defaults)
        #expect(store.load() == nil)
        store.save(SampleFlowSaved(step: .youreIn, answers: ["people": "priya."]))
        #expect(UserDefaultsFlowStore(defaults: defaults).load() == SampleFlowSaved(step: .youreIn, answers: ["people": "priya."]))
        store.clear()
        #expect(store.load() == nil)
    }

    // MARK: Getting ready (GR.ready)

    @Test("getting ready: the answer is kept on the flow and comes back after a relaunch; made raises the tease")
    func gettingReadyKeepsAndEnds() async {
        let store = MemoryFlowStore(SampleFlowSaved(step: .gettingReady))
        let model = flow(store)
        // a relaunch this far on is after the tear: the ticket is spent, shown still
        #expect(model.invite.phase == .youreIn)
        let page = GettingReadyModel(
            firstRun: model.firstRun,
            episode: SampleFirstEpisode(scenario: .ready),
            dreaming: NoDreaming(),
            listening: SampleListening(clock: FlowImmediateClock(), ends: false, waits: false),
            clock: FlowImmediateClock()
        )
        page.onAnswered = { key, words in model.answered(key, words: words) }
        var made = 0
        page.onReady = {
            made += 1
            model.send(.episodeReady)
        }
        await page.sendTyped("the investor call on thursday")
        #expect(model.answers[.thisWeek] == "the investor call on thursday")
        await page.run()
        #expect(made == 1)
        // made: the tease rises over getting ready
        #expect(model.step == .tease)

        // a relaunch at the tease keeps getting ready's words under it
        let again = flow(store)
        #expect(again.step == .tease)
        let resumed = GettingReadyModel(
            firstRun: again.firstRun,
            episode: again.gettingReadyEpisode(),
            dreaming: NoDreaming(),
            listening: again.listening,
            kept: again.answers[.thisWeek],
            clock: FlowImmediateClock()
        )
        #expect(resumed.summary == nil)
        #expect(resumed.spokenWords == "the investor call on thursday")
    }

    @Test("connect: continue moves on to the rest of the questions and is kept; back goes to the first half; a connection lasts the flow; F263: no way on without one")
    func connectMovesOnToGettingReady() async {
        let store = MemoryFlowStore()
        let model = flow(store, start: .connect)
        #expect(model.step == .connect)
        await ConnectModel(data: model.connect, onDone: { _ in }, onBack: {}).connect("apple_health")
        #expect(model.connect.knowsYou.filled == 2)
        model.send(.connectBack)
        #expect(model.step == .questions)
        model.send(.questionsDone)
        #expect(model.step == .connect)
        model.send(.connectDone)
        #expect(model.step == .questionsRest)
        #expect(store.saved?.step == .questionsRest)
        // F263: with nothing connected the page's only exit forward does nothing
        let none = flow(MemoryFlowStore(), start: .connect)
        let page = ConnectModel(data: SampleConnect(scenario: .connectNone), onDone: { _ in none.send(.connectDone) }, onBack: { none.send(.connectBack) })
        page.continueOn()
        #expect(none.step == .connect)
    }

    @Test("getting ready's sample episode starts when the page first asks, not at launch, and stays the same one")
    func episodeStartsWithThePage() {
        let model = flow(MemoryFlowStore(), start: .splash)
        let first = model.gettingReadyEpisode()
        #expect(model.gettingReadyEpisode() === first)
        guard case let .waiting(since) = first.state else {
            Issue.record("the sample episode should be waiting")
            return
        }
        // Paper's 55%: 66 s into the wait as the page opens
        #expect(abs(Date().timeIntervalSince(since) - SampleFirstEpisode.makingElapsed) < 5)
    }
}

/// A clock whose sleeps end at once (the sample's pretend save, without waiting).
private struct FlowImmediateClock: Clock {
    typealias Instant = ContinuousClock.Instant

    var now: Instant {
        ContinuousClock.now
    }

    var minimumResolution: Duration {
        .zero
    }

    func sleep(until _: Instant, tolerance _: Duration?) async throws {}
}
