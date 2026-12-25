//
//  FirstRunScreens+Launcher.swift
//  First run's screens in the launcher (T02): `-Screen first-run -State questions|questions-resume|
//  questions-offline|questions-still|questions-quick|questions-chat…` opens ON-3–9 on `SampleFirstRunData` in that
//  scenario (still / quick: Paper's listening and quick-answers frames); `-State privacy` opens ON-5
//  on a silent ~8 s sample read-aloud, after which the page moves on; `-State connect|connect-3of6`
//  opens ON-6 on the sample sources (calendar connected, or all three); `-State getting-ready|
//  getting-ready-still` opens ON-10 on the sample listening and episode; `-State paywall|paywall-still|
//  paywall-nudge` opens ON-12 on the sample (dummy) plans; `-State first-home|
//  first-home-still` opens ON-13 (the journal's first day) on the day-one sample and Paper's recap. Nothing is mounted in the
//  app yet (FR.root): when a page is left it says so in a quiet line.
//
#if DEBUG
import SwiftUI

extension ScreenRegistry {
    static let firstRunScreens: [LaunchableScreen] = [
        LaunchableScreen(
            id: "first-run",
            states: FirstRunScenario.allCases.map(\.rawValue) + PrivacyScenario.allCases.map(\.rawValue)
                + ConnectScenario.allCases.map(\.rawValue)
                + GettingReadyScenario.allCases.map(\.rawValue) + PaywallScenario.allCases.map(\.rawValue)
                + FirstHomeScenario.allCases.map(\.rawValue)
        ) { arguments in
            if let firstHome = FirstHomeScenario(rawValue: arguments.state) {
                return AnyView(FirstHomeLaunch(scenario: firstHome))
            }
            if let privacy = PrivacyScenario(rawValue: arguments.state) {
                return AnyView(PrivacyLaunch(scenario: privacy))
            }
            if let connect = ConnectScenario(rawValue: arguments.state) {
                return AnyView(ConnectLaunch(scenario: connect))
            }
            if let gettingReady = GettingReadyScenario(rawValue: arguments.state) {
                return AnyView(GettingReadyLaunch(scenario: gettingReady))
            }
            if let paywall = PaywallScenario(rawValue: arguments.state) {
                return AnyView(PaywallLaunch(scenario: paywall))
            }
            return AnyView(QuestionsLaunch(scenario: FirstRunScenario(rawValue: arguments.state) ?? .questions))
        },
    ]
}

/// ON-3–9 on the sample data for one scenario, through the seam, the way the host will mount it.
struct QuestionsLaunch: View {
    @State private var data: SampleFirstRunData
    @State private var done = false
    /// The film's own model, so it can be typed into; nil for every other state.
    @State private var film: QuestionsModel?
    private let scenario: FirstRunScenario

    init(scenario: FirstRunScenario) {
        self.scenario = scenario
        let data = SampleFirstRunData(scenario: scenario)
        _data = State(initialValue: data)
        if scenario == .questionsChat, ProcessInfo.processInfo.arguments.contains("-ChatFilm") {
            let model = QuestionsModel(data: data)
            model.startChat()
            _film = State(initialValue: model)
        }
    }

    var body: some View {
        if done {
            // stands in for the host's next page (getting ready, P05.min)
            Text("questions done")
                .rText(.textMd)
                .foregroundStyle(RColor.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RColor.backgroundCanvas)
                .accessibilityIdentifier("questions.done")
        } else if let film {
            QuestionsPage(model: film)
                .task { await Self.walkthrough(film) }
        } else {
            QuestionsPageContainer(data: data, kept: scenario.kept, chats: scenario.isChat || Flows.chatInFirstRun) { done = true }
        }
    }
}

extension QuestionsLaunch {
    /// O.chat's film (`-State questions-chat -SampleVoice heard -ChatFilm`): the first two questions are spoken (the
    /// sample's ear and voice), then sam types: asks why, answers in two words, answers the smaller question, skips
    /// one, and answers the last.
    static func walkthrough(_ model: QuestionsModel) async {
        await reach(.onYourMind, on: model)
        model.typeInstead()
        for words in ["why do you ask?", "the raise", "the call on thursday. i keep rehearsing it in the shower."] {
            await type(words, on: model)
        }
        await reach(.careMost, on: model)
        await type("skip", on: model)
        await reach(.struggle, on: model)
        await type("sleep. i keep pushing bedtime past one, and then the mornings are gone.", on: model)
    }

    private static func reach(_ key: Flows.QuestionKey, on model: QuestionsModel) async {
        while model.question?.key != key, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }
        try? await Task.sleep(for: .seconds(2))
    }

    private static func type(_ words: String, on model: QuestionsModel) async {
        for letter in words {
            model.draft.append(letter)
            try? await Task.sleep(for: .milliseconds(35))
        }
        try? await Task.sleep(for: .milliseconds(500))
        let text = model.draft
        await model.sendTyped(text)
        try? await Task.sleep(for: .seconds(2))
    }
}

/// ON-5 on the sample read-aloud, on the real clock, the way the host will mount it.
struct PrivacyLaunch: View {
    @State private var model: PrivacyModel?
    @State private var left: String?
    /// One state today; kept so a later state (a real voice, 0.2) is a case, not a new screen.
    let scenario: PrivacyScenario

    var body: some View {
        if let left {
            // stands in for the host's next or previous page (connect ON-6, or the last question)
            Text(left)
                .rText(.textMd)
                .foregroundStyle(RColor.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RColor.backgroundCanvas)
                .accessibilityIdentifier("privacy.left")
        } else if let model {
            PrivacyPage(model: model)
        } else {
            RColor.backgroundCanvas
                .ignoresSafeArea()
                .onAppear { model = makeModel() }
        }
    }

    private func makeModel() -> PrivacyModel {
        PrivacyModel(
            readAloud: SamplePrivacyReadAloud(clock: ContinuousClock()),
            onAdvance: { left = "privacy done" },
            onBack: { left = "back to the questions" }
        )
    }
}

/// ON-6 on the sample sources, the way the host will mount it. Continue and back say where they would go in a
/// quiet line (the host's next or previous page isn't mounted here). `connect-walkthrough` plays F263's film by itself.
struct ConnectLaunch: View {
    let scenario: ConnectScenario
    @State private var model: ConnectModel?
    @State private var left: String?

    init(scenario: ConnectScenario) {
        self.scenario = scenario
    }

    var body: some View {
        if let left {
            // stands in for the rest of the questions or privacy (ON-5)
            Text(left)
                .rText(.textMd)
                .foregroundStyle(RColor.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RColor.backgroundCanvas)
                .accessibilityIdentifier("connect.left")
        } else if let model {
            ConnectPage(model: model)
                .task {
                    guard scenario == .connectWalkthrough else { return }
                    await Self.walkthrough(model)
                }
        } else {
            RColor.backgroundCanvas
                .ignoresSafeArea()
                .onAppear {
                    model = ConnectModel(
                        data: SampleConnect(scenario: scenario),
                        onDone: { _ in left = "continue: on to the rest of the questions" },
                        onBack: { left = "back to privacy" }
                    )
                }
        }
    }

    /// F263's film: continue with nothing connected (nothing happens; the reason stays), google fails (the calm
    /// line), the retry lands, continue goes on.
    @MainActor
    private static func walkthrough(_ model: ConnectModel) async {
        let beat = Duration.milliseconds(1800)
        try? await Task.sleep(for: beat)
        model.continueOn()
        try? await Task.sleep(for: beat)
        await model.connect("google")
        try? await Task.sleep(for: beat + beat)
        await model.connect("google")
        try? await Task.sleep(for: beat + beat)
        model.continueOn()
    }
}

/// ON-12 on the sample plans. `paywall`: a plan moves on (a quiet line stands in for first home until
/// the flow step lands); `paywall-still`: the same frame, held for the 1:1 comparison (taps stay put);
/// `paywall-nudge`: the still, with the mini-player's play pressed for the nudge film (once, then three quick).
struct PaywallLaunch: View {
    let scenario: PaywallScenario
    @State private var left: PaywallModel.Choice?
    @State private var model: PaywallModel?

    var body: some View {
        if let left {
            Text("paywall done · \(left == .yearly ? "yearly" : "monthly")")
                .rText(.textMd)
                .foregroundStyle(RColor.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RColor.backgroundCanvas)
                .accessibilityIdentifier("paywall.left")
        } else if let model {
            // the still and the nudge film hold everything in place; `paywall` plays the build-up (F330)
            PaywallPage(model: model, still: scenario != .paywall)
                .task {
                    guard scenario == .paywallNudge else { return }
                    for wait in PaywallScenario.nudgeFilm {
                        try? await Task.sleep(for: wait)
                        model.nudge()
                    }
                }
        } else {
            RColor.backgroundCanvas
                .ignoresSafeArea()
                .onAppear {
                    // the held states answer "cancelled", so a stray tap keeps the plans on screen
                    let paywall = SamplePaywall(answer: scenario == .paywall ? .subscribed : .cancelled)
                    model = PaywallModel(paywall: paywall) { choice in
                        left = choice
                    }
                }
        }
    }
}

/// ON-10 on the sample seams, on the real clock: `getting-ready` hears an invented answer and is made
/// about 30 s later; `getting-ready-still` holds Paper's frame. Nothing is mounted after it yet (the
/// tease, ON-11): when it is made the line fills, VoiceOver hears it, and the page stays.
struct GettingReadyLaunch: View {
    let scenario: GettingReadyScenario
    @State private var firstRun = SampleFirstRunData(scenario: .questions)
    @State private var episode: SampleFirstEpisode
    @State private var listening: SampleListening
    @State private var dreaming: SampleDreaming

    init(scenario: GettingReadyScenario) {
        self.scenario = scenario
        _episode = State(initialValue: SampleFirstEpisode(scenario: scenario.episode))
        _listening = State(initialValue: SampleListening(ends: scenario.utteranceEnds, waits: scenario.utteranceEnds))
        _dreaming = State(initialValue: SampleDreaming(lines: scenario.dreamLines))
    }

    var body: some View {
        GettingReadyPageContainer(firstRun: firstRun, episode: episode, dreaming: dreaming, listening: listening)
    }
}

/// The launcher's ON-13 states.
enum FirstHomeScenario: String, CaseIterable {
    /// First home as the flow shows it: the card pops once, and plays the tease in the player sheet.
    case firstHome = "first-home"
    /// The same frame, still, for the 1:1 comparison with Paper (no pop).
    case firstHomeStill = "first-home-still"
    /// F345: a long welcome letter, with lines that repeat each other (the card condenses them, scrolls inside, the
    /// arrow goes and the box types its prompts).
    case firstHomeLong = "first-home-long"

    private static let longLetter = [
        "You're building your own product, a small studio's first app, and you're at the point of deciding when to stop "
            + "building and start showing it to people.",
        "You're building a product at a small studio. Right now you're deciding when to stop building and start showing it to people.",
        "You're in london for now, but the life you picture a year out has more room in it: slower mornings, a garden, "
            + "and friends close enough to walk to.",
        "Sleep is the thing you keep trading away. You notice it on the days after, and you'd like evenings that end before midnight.",
        "The people you'd protect time for are your sister and maya, and you'd like to see your brother more than you do.",
    ]

    /// The sample of what Retro learned, for the long state: four paragraphs, two of them saying the same thing.
    var learned: FirstDayLearned {
        guard self == .firstHomeLong else { return FirstDayLearned() }
        return FirstDayLearned(sample: [FirstDayLearned.Area(title: "who you are", lines: Self.longLetter)])
    }
}

/// ON-13 on the journal's day-one sample, with Paper's recap words (the flow passes the person's own).
struct FirstHomeLaunch: View {
    let scenario: FirstHomeScenario
    @State private var data = SampleJournalData(scenario: .dayOne)

    var body: some View {
        FirstHomePage(
            recap: .paper,
            celebrate: scenario != .firstHomeStill,
            today: SampleJournalContent.today,
            learned: scenario.learned
        ) { onCollapse in
            PlayerSheetModel(
                playback: SamplePlayback(scenario: .tease, clock: ContinuousClock()),
                transcript: SampleTranscript.tease,
                onCollapse: onCollapse
            )
        }
        .environment(\.journalData, data)
    }
}

#Preview("questions · fresh") { QuestionsLaunch(scenario: .questions) }
#Preview("questions · resume") { QuestionsLaunch(scenario: .questionsResume) }
#Preview("questions · offline") { QuestionsLaunch(scenario: .questionsOffline) }
#Preview("questions · still (Paper 1F6C-0)") { QuestionsLaunch(scenario: .questionsStill) }
#Preview("questions · quick answers") { QuestionsLaunch(scenario: .questionsQuick) }
#Preview("privacy") { PrivacyLaunch(scenario: .privacy) }
#Preview("connect") { ConnectLaunch(scenario: .connect) }
#Preview("paywall") { PaywallLaunch(scenario: .paywall) }
#Preview("first home") { FirstHomeLaunch(scenario: .firstHomeStill) }
#endif
