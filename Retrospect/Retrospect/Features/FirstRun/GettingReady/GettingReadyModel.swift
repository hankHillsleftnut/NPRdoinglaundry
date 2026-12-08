//
//  GettingReadyModel.swift
//  GR.ready, ON-10 getting ready (Paper p-J-0 26LG-0): the page's decisions, apart from the view so
//  they can be tested on a test clock. Retro asks one more question while the first episode is made.
//  The person keeps answering, by voice or by typing; each answer goes in (`this.week` on
//  `Flows.FirstRun`) and the "going in" chip shows what was just said. While the page is on screen
//  it asks `Flows.FirstEpisode` every 10 s whether the episode is made (the watch from #191's
//  FirstEpisodeModel, moved here); the card's line follows the wait against "~2 min". Once made, the
//  host hears `onReady` exactly once (the tease, ON-11, opens there). No back, no slow, no failed
//  look (founder decision 10). Nothing here logs: the words are the person's.
//  Change 48 (dreaming E1, F243): while it waits, Retro thinks aloud, one line at a time.
//  Dreaming callback (founder, 7 Dec; tester F021): the page opens on its promise, "i'm dreaming about you." and
//  "go live your day, and i'll let you know", with no sources or counts. Under it, quietly, one
//  thought at a time, built from the person's own onboarding answers (neutral lines when there are none); the read's
//  calendar and mail lines are no longer shown here. "call me back" asks iOS for notifications the first time (the
//  button is the reason), arms the callback (`Flows.StoryCallback`: one local notification when the first story is
//  made) and lets the person go, at any time: no 15-minute gate. The mic never opens on arrival; only "or stay, and
//  keep talking" opens the conversation.
//
import Foundation
import Observation

@MainActor @Observable
final class GettingReadyModel {
    typealias Key = Flows.QuestionKey

    /// The page's one state. `making` is the drawn one; `ready` is the moment before the host moves on.
    enum Phase: Equatable {
        /// The episode is being made; the person can leave (and be called back) or stay and talk.
        case making
        /// The episode is made: unfinished answers stay editable before the host is told.
        case ready
        /// The week ended quiet, so no episode is coming: the server's line, and the way out.
        case quiet(line: String)
    }

    /// One word heard (or typed), as the page shows it under the question.
    struct Word: Identifiable, Equatable {
        /// Unique per utterance, place and spelling, so a word that changes arrives again.
        let id: String
        let text: String
        /// Still being recognised: drawn soft (Paper 26MY-0: blur 2, opacity.pending) until final.
        var isPending: Bool
    }

    /// ON-10's place in the flow: 92% in Paper (26NC-0), arriving from connect's 55% (21CF-0).
    static let progress = FlowProgress(from: 0.55, to: 0.92)

    /// Where the flow's bar stands on this page: its place while the episode is made (`shown`), and full,
    /// exactly, once it is made (change 38: the first run's bar ends full).
    static func flowFraction(phase: Phase, shown: Double) -> Double {
        phase == .ready ? 1 : shown
    }

    /// How often the page asks while the episode is being made (#191's watch).
    static let refreshEvery: Duration = .seconds(10)
    /// The wait the card promises ("~2 min"); the line follows it.
    static let expectedWait: TimeInterval = 120
    /// While making, the line never reaches the end on its own: only "made" fills it.
    static let makingCap = 0.95
    /// How long one thought stays before the next takes over (two of the prototype's 1.6 s beats: read, not glanced at).
    static let lineHold: Duration = .milliseconds(3200)

    private(set) var phase: Phase = .making
    /// The thoughts the page goes round, from the person's own answers (`thoughts(from:)`).
    private(set) var thoughts: [Flows.DreamLine]
    /// The thought on screen: the first from the first frame.
    private(set) var thought: Flows.DreamLine?
    /// "or stay, and keep talking" was tapped: the conversation (the field and the mic) is open.
    private(set) var isStaying = false
    /// "call me back" is asking iOS: the button waits, so a second tap does nothing.
    private(set) var isCallingBack = false
    /// The words under the question: the utterance being heard, or the last typed answer.
    private(set) var words: [Word] = []
    /// What the "going in" bubble shows: a real summary of what the person said (F54). No backend source
    /// supplies one yet, so this stays nil and the bubble stays hidden; the person's literal words are never shown there.
    private(set) var summary: String?
    /// The card's line, 0…1.
    private(set) var episodeProgress: Double = 0
    /// Counts answers that weren't kept, so the page says so once each.
    private(set) var failures = 0
    /// The last answer handed over wasn't kept (until one is): the error haptic fires once per run.
    private(set) var isFailing = false
    /// What VoiceOver hears about the answer that wasn't kept; nil while nothing failed.
    var failureLine: String? {
        isFailing ? (failedOffline ? QuestionsModel.offlineLine : QuestionsModel.refusedLine) : nil
    }

    @ObservationIgnored private var failedOffline = false

    /// The composer's words while typing.
    var draft = "" {
        didSet {
            if draft != oldValue {
                spokenDraft = nil
            }
        }
    }

    /// The composer's look: muted (no mic) on arrival (F021); listening once the person stays, with an ear.
    private(set) var composerMode: RVoiceComposer.Mode = .muted

    /// Each answer the seam kept, for a host that keeps the words (the sample flow).
    @ObservationIgnored var onAnswered: (Key, String) -> Void = { _, _ in }
    /// The episode is made. Called once.
    @ObservationIgnored var onReady: () -> Void = {}
    /// The person left ("call me back", or "go to my journal" on a quiet week). Called once, and never after `onReady`.
    @ObservationIgnored var onLeave: () -> Void = {}

    @ObservationIgnored private let firstRun: any Flows.FirstRun
    @ObservationIgnored private let episode: any Flows.FirstEpisode
    @ObservationIgnored private let callback: any Flows.StoryCallback
    /// The person's onboarding answers the thoughts are built from; `this.week` joins when it is kept here.
    @ObservationIgnored private var answers: [Key: String]
    /// Nil until the live ear exists: the page is then a typed page.
    @ObservationIgnored private let listening: (any Flows.Listening)?
    @ObservationIgnored private let clock: any Clock<Duration>
    @ObservationIgnored private let now: () -> Date
    /// The last answer the seam kept: the chip falls back to it when a send isn't kept.
    @ObservationIgnored private var kept: String?
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var isOnScreen = false
    /// Words heard but not sent yet (the utterance hasn't ended).
    @ObservationIgnored private var utteranceOpen = false
    @ObservationIgnored private var carried: [String] = []
    @ObservationIgnored private var carriedSpoken = false
    @ObservationIgnored private var spokenDraft: String?
    @ObservationIgnored private var utterance = 0
    /// Counts sends, so a late outcome of an older one never overwrites a newer answer.
    @ObservationIgnored private var sends = 0
    @ObservationIgnored private var pendingSends = 0
    /// `onReady` or `onLeave` has fired: the other never does.
    @ObservationIgnored private var hasExited = false

    /// `kept`: the `this.week` answer from an earlier launch (resume): it shows, and the chip holds it.
    /// `answers`: the person's onboarding answers, for the thoughts (never logged, never sent from here).
    init(
        firstRun: any Flows.FirstRun,
        episode: any Flows.FirstEpisode,
        listening: (any Flows.Listening)?,
        callback: any Flows.StoryCallback = NoStoryCallback(),
        answers: [Flows.QuestionKey: String] = [:],
        kept: String? = nil,
        clock: any Clock<Duration> = ContinuousClock(),
        now: @escaping () -> Date = { Date() }
    ) {
        self.firstRun = firstRun
        self.episode = episode
        self.listening = listening
        self.callback = callback
        self.clock = clock
        self.now = now
        var answers = answers
        if let kept, !kept.isEmpty, answers[.thisWeek] == nil {
            answers[.thisWeek] = kept
        }
        self.answers = answers
        thoughts = Self.thoughts(from: answers)
        thought = thoughts.first
        if let kept, !kept.isEmpty {
            self.kept = kept
            words = Self.words(Self.split(kept), utterance: 0, pendingLast: false)
        }
        // the first frame draws the line where the wait is, not at 0; the hand-off waits for `run()`,
        // after the host has set `onReady`
        switch episode.state {
        case let .waiting(since):
            episodeProgress = Self.progress(since: since, now: now())
        case let .quiet(line):
            phase = .quiet(line: line)
            thought = Flows.DreamLine(id: "quiet", text: line)
            episodeProgress = 0
        case .ready, .unavailable:
            episodeProgress = 1
        }
    }

    isolated deinit {
        listener?.cancel()
    }

    // MARK: - Pure rules

    /// The card's line while making: the wait against `expectedWait`, never past `makingCap`.
    static func progress(since: Date, now: Date) -> Double {
        let share = now.timeIntervalSince(since) / expectedWait
        return min(max(share, 0), makingCap)
    }

    /// Words for one utterance; the last is pending while it is still being recognised.
    static func words(_ texts: [String], utterance: Int, pendingLast: Bool) -> [Word] {
        texts.enumerated().map { index, text in
            Word(id: "\(utterance)-\(index)-\(text)", text: text, isPending: pendingLast && index == texts.count - 1)
        }
    }

    /// Pure: which thought comes next. In order; after the last it goes round again; one thought stays.
    static func nextThought(after current: String?, in lines: [Flows.DreamLine]) -> Flows.DreamLine? {
        guard !lines.isEmpty else { return nil }
        guard let current, let index = lines.firstIndex(where: { $0.id == current }) else { return lines[0] }
        return lines[(index + 1) % lines.count]
    }

    /// What the words say, as one line.
    var spokenWords: String {
        words.map(\.text).joined(separator: " ")
    }

    // MARK: - Page events

    /// The page's `.task`: watch the episode until it is made or the page goes away. The mic stays closed (F021):
    /// it opens only once the person stays (or comes back to a page where they had).
    func run() async {
        isOnScreen = true
        if composerMode == .listening {
            startListening()
        }
        await watch()
    }

    /// The page's second `.task`: one thought at a time, each held `lineHold`, round and round until the page goes
    /// away (it outlives the episode watch: a ready page can still be waiting on the person's last words).
    func think() async {
        while !Task.isCancelled {
            do {
                try await clock.sleep(for: Self.lineHold)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            showNextThought()
        }
    }

    /// The next thought onto the page; a quiet week holds the server's own line.
    func showNextThought() {
        if case let .quiet(line) = phase {
            thought = Flows.DreamLine(id: "quiet", text: line)
            return
        }
        let next = Self.nextThought(after: thought?.id, in: thoughts)
        if next != thought {
            thought = next
        }
    }

    /// "call me back": the first time, iOS is asked for notifications (the button is the reason); granted or not,
    /// the callback is armed (it only sends with permission) and the person leaves the way "go to my journal" did.
    /// A quiet week has nothing to call back about: the button is "go to my journal" and just leaves. Fires once,
    /// and never once the episode has handed off.
    func callMeBackTapped() async {
        guard !hasExited, !isCallingBack else { return }
        if case .quiet = phase {
            leave()
            return
        }
        isCallingBack = true
        if await callback.permission() == .notDetermined {
            await callback.requestPermission()
        }
        isCallingBack = false
        guard !hasExited else { return }
        callback.arm(answers: answers)
        leave()
    }

    /// "or stay, and keep talking": the conversation opens, and only now the mic (with an ear; typed without one).
    func stayTapped() {
        guard !isStaying, !hasExited else { return }
        isStaying = true
        if hasEar {
            setComposerMode(.listening)
        }
    }

    /// Whether there is an ear: without one the mic corner is hidden and the page is typed.
    var hasEar: Bool {
        listening != nil
    }

    /// The primary button's words: "call me back", or "go to my journal" when no story is coming.
    var leaveTitle: String {
        if case .quiet = phase {
            return Self.journalPill
        }
        return Self.callMeBack
    }

    /// The card's line: the server's own when the week ended quiet, else the making line.
    var cardLine: String {
        if case let .quiet(line) = phase {
            return line
        }
        return Self.cardLine
    }

    /// What VoiceOver hears when the page changes under the person; nil for the plain wait.
    var announcement: String? {
        switch phase {
        case .making: nil
        case .ready: Self.readyAnnouncement
        case let .quiet(line): "\(line) \(Self.journalPill)"
        }
    }

    func pageLeft() {
        isOnScreen = false
        stopListening()
    }

    /// The page is still mounted but something sits over it (the tease): no listening while it does, and
    /// the draft and words stay. Off again, the ear comes back if the composer was listening.
    func setListeningPaused(_ paused: Bool) {
        if paused {
            isOnScreen = false
            stopListening()
        } else if !isOnScreen {
            isOnScreen = true
            if composerMode == .listening {
                startListening()
            }
        }
    }

    /// The composer's corner switched talking and typing. Muted: listening stops and any words heard
    /// but not sent move into the field, so nothing said is lost. Listening again: it listens.
    func setComposerMode(_ mode: RVoiceComposer.Mode) {
        guard mode != composerMode else { return }
        composerMode = mode
        if mode == .muted {
            stopListening()
            if utteranceOpen {
                utteranceOpen = false
                draft = QuestionsModel.restored(failed: spokenWords, typed: draft)
                // the half-heard words now live in the field; the page shows the last kept answer
                words = Self.words(Self.split(kept), utterance: utterance, pendingLast: false)
            }
        } else if mode == .listening, isOnScreen {
            carriedSpoken = spokenDraft == draft
            carried = Self.split(draft)
            draft = ""
            if !carried.isEmpty {
                utterance += 1
                utteranceOpen = true
                words = Self.words(carried, utterance: utterance, pendingLast: false)
            }
            startListening()
        }
    }

    /// The live voice level for the waveform, 0...1 (nil: the bars rest).
    var level: Double? {
        composerMode == .listening ? listening?.level : nil
    }

    /// Ends the answer now. No Done button any more (F47): the ear ends it after five quiet seconds.
    func finishListening() {
        guard composerMode == .listening else { return }
        listening?.finish()
    }

    /// One thing heard.
    func heard(_ event: Flows.Heard) async {
        switch event {
        case let .partial(texts):
            if !utteranceOpen {
                utteranceOpen = true
                utterance += 1
            }
            words = Self.words(carried + texts, utterance: utterance, pendingLast: true)
        case let .timedOut(texts):
            let spoken = (carried.isEmpty || carriedSpoken) && draft.isEmpty
            words = Self.words(carried + texts, utterance: utterance, pendingLast: false)
            utteranceOpen = true
            setComposerMode(.muted)
            if spoken {
                spokenDraft = draft
            }
            carried = []
        case .ended:
            guard utteranceOpen else {
                setComposerMode(.muted)
                handOffIfReady()
                return
            }
            utteranceOpen = false
            for index in words.indices {
                words[index].isPending = false
            }
            let spoken = spokenWords
            let given: Flows.FirstRunQuestion.Given = carried.isEmpty || carriedSpoken ? .voice : .typed
            carried = []
            setComposerMode(.muted)
            await send(spoken, given: given)
        }
    }

    /// The composer's send (typing).
    func sendTyped(_ text: String) async {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return }
        let given: Flows.FirstRunQuestion.Given = spokenDraft == text ? .voice : .typed
        draft = ""
        utterance += 1
        words = Self.words(Self.split(typed), utterance: utterance, pendingLast: false)
        await send(typed, given: given)
    }

    // MARK: - Private

    /// Hands one answer to the seam. Kept: the chip holds it. Not kept: the chip goes back to the
    /// last kept answer, the words wait in the field (typing), and the page says so once.
    /// Sends can overlap (a voice answer still saving when a typed one goes): only the newest
    /// decides what the chip, the kept answer and the field show; an older one's outcome is the
    /// seam's alone (it already holds or keeps those words).
    private func send(_ text: String, given: Flows.FirstRunQuestion.Given) async {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        sends += 1
        pendingSends += 1
        let attempt = sends
        let session = utterance
        defer {
            pendingSends -= 1
            handOffIfReady()
        }
        let outcome = await firstRun.answer(.thisWeek, text: words, given: given)
        guard attempt == sends else { return }
        switch outcome {
        case .saved:
            kept = words
            isFailing = false
            // this week joins the thoughts; the one on screen keeps its place
            answers[.thisWeek] = words
            thoughts = Self.thoughts(from: answers)
            onAnswered(.thisWeek, words)
        case let .failedKept(failure):
            failedOffline = failure.isOffline
            failures += 1
            isFailing = true
            draft = QuestionsModel.restored(failed: words, typed: draft)
            // the words are in the field now: show it
            if session == utterance {
                setComposerMode(.muted)
            }
        }
    }

    /// Words of a line, for the page.
    private static func split(_ line: String?) -> [String] {
        line?.split(separator: " ").map(String.init) ?? []
    }

    private func startListening() {
        listener?.cancel()
        guard let listening else { return }
        let stream = listening.listen()
        listener = Task { [weak self] in
            for await event in stream {
                guard let self, !Task.isCancelled else { return }
                await heard(event)
            }
        }
    }

    /// Out: no more listening, and the host hears it once.
    private func leave() {
        hasExited = true
        stopListening()
        onLeave()
    }

    private func stopListening() {
        listener?.cancel()
        listener = nil
        listening?.stop()
    }

    /// Still waiting for the episode: the watch carries on.
    private var isWaiting: Bool {
        phase == .making
    }

    /// #191's watch: settle, then ask every `refreshEvery` until made or quiet; a cancelled page ends it.
    private func watch() async {
        await settle()
        while isWaiting {
            do {
                try await clock.sleep(for: Self.refreshEvery)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await episode.refresh()
            guard !Task.isCancelled else { return }
            await settle()
        }
    }

    /// Reads the seam: the line while waiting; made (with or without its audio) hands off.
    private func settle() async {
        switch episode.state {
        case let .waiting(since):
            episodeProgress = Self.progress(since: since, now: now())
        case let .quiet(line):
            guard isWaiting else { return }
            phase = .quiet(line: line)
            thought = Flows.DreamLine(id: "quiet", text: line)
            episodeProgress = 0
        case .ready, .unavailable:
            await becomeReady()
        }
    }

    /// Made: the page stays editable until every answer is explicitly sent and kept.
    private func becomeReady() async {
        guard isWaiting, !hasExited else { return }
        phase = .ready
        episodeProgress = 1
        handOffIfReady()
    }

    /// The person cleared their words after the episode was made: nothing is left to wait for.
    func draftChanged() {
        handOffIfReady()
    }

    private func handOffIfReady() {
        guard phase == .ready, !hasExited, !utteranceOpen, draft.isEmpty, pendingSends == 0, !isFailing else { return }
        hasExited = true
        onReady()
    }

    // MARK: - Words (lowercase is the design system's; no em dashes)

    /// The dreaming callback's promise (founder, 7 Dec), the first thing on screen.
    static let title = "i'm dreaming about you."
    static let body = "this takes a few minutes. go live your day, and i'll let you know when your first story is ready."
    /// What VoiceOver calls the thought (never shown: the page has one title and one line, founder 7 Dec).
    static let thinkingLabel = "what i'm thinking about"
    /// The one primary button.
    static let callMeBack = "call me back"
    /// The quiet way to stay; only this opens the mic.
    static let stay = "or stay, and keep talking"
    /// The field's prompt once the person stays (Paper ON-10 26LG-0).
    static let question = "while i get your first episode ready: what's one thing you want this week to go well?"
    static let cardTitle = "your first episode"
    static let cardLine = "weaving in what you just said · ~2 min"
    static let keepTalking = "keep talking; it all goes in."
    /// Read when the page arrives: the promise.
    static let arrival = "\(title) \(body)"
    /// Read when the episode is made.
    static let readyAnnouncement = "your first episode is ready."
    /// The way out when the week ended quiet (no story is coming, so nothing to call back about).
    static let journalPill = "go to my journal"
}
