//
//  QuestionsModel.swift
//  P02.min, ON-3–9: what the questions page shows and does, from `Flows.FirstRun`. One
//  question at a time, in the seam's order, starting at the first one not answered (resume);
//  a send hands the words to the seam and moves to the next unanswered question; a failure
//  keeps the words in the composer with the offline line and stays put; back goes to the
//  previous question with its answer kept and back in the composer (sent unchanged, it moves on
//  without resending); once all are answered it finishes the seam once and tells the host. No network, no logs.
//  QU.followups.a: with an ear on the seam (`Flows.FirstRun.listening(for:)`, #201's Listening), each new question is
//  answered out loud: the composer listens, the words land under the question one by one, and five quiet
//  seconds after speech (the ear's) end the answer and send it as `.voice`; there is no Done (F47). Mic off moves the words
//  heard so far into the field and keeps typing on (QC-3 lead); the mic listens again.
//  QU.followups.b: a question may offer quick answers; a chip tap puts its words in the field.
//  WK.onboarding-voice: with a voice on the seam it is a conversation (QuestionsModel+Voice.swift): Retro asks, the
//  person answers, the quiet accepts it, Retro reflects it back, then asks the next. Commands in the words ("skip",
//  "go back", "repeat that") are `VoiceRules`; every timing is `VoiceTiming`; the turns are `VoiceTurn`.
//
import Foundation
import Observation

@MainActor
@Observable
final class QuestionsModel {
    typealias Key = Flows.QuestionKey

    let data: any Flows.FirstRun
    /// The questions this page asks, in order: its part of the seam's, without any key the app doesn't know.
    let questions: [Flows.FirstRunQuestion]
    /// Which stretch of the first run's questions this page asks (QuestionsModel+Parts.swift).
    let part: Part

    /// The composer's words for the question on screen.
    var draft = "" {
        didSet {
            if draft != oldValue {
                spokenDraft = nil
            }
        }
    }

    /// Which question is on screen.
    private(set) var index: Int
    /// The words sent for each question this session, shown under the question when you go back.
    private(set) var answers: [Key: String] = [:]
    /// The question whose last send wasn't kept (its words are back in the composer), until one is.
    internal(set) var failedKey: Key?
    /// Counts failed sends, so the page announces each one once.
    internal(set) var failures = 0
    /// A send is on its way to the seam.
    private(set) var isSending = false
    /// `finishQuestions()` has been called (once, ever, for this model).
    private(set) var isFinished = false

    /// The composer's state: listening (the ear is open), thinking (an answer is on its way), typing.
    enum Composer: Equatable {
        case listening, thinking, typing
    }

    /// What the composer shows. Typing without an ear (the page as #190 built it).
    internal(set) var composer: Composer = .typing
    /// The words heard so far for the question on screen, in order; the last stays soft while it is
    /// still being recognised (Paper 1F6S-0). The same words ON-10 shows (#201's HeardWords).
    internal(set) var heard: [GettingReadyModel.Word] = []

    // WK.onboarding-voice (QuestionsModel+Voice.swift): the spoken turn; the mic refused (O6); an answer over the
    // limit (O7); questions skipped this session (never sent, asked again on a later launch).
    internal(set) var phase: VoiceTurn.Phase = .typing
    internal(set) var micRefused = false
    internal(set) var tooLongKey: Key?
    internal(set) var skippedKeys: Set<Key> = []
    var chat: QuestionsChat? // O.chat: the conversation so far, when the page is a chat (QuestionsModel+Chat.swift); nil: one question at a time
    /// F338: a line of Retro's with no audio (the voice door failed), shown under the question; never spoken by the phone.
    internal(set) var silentLine: String?
    /// F339: Retro is saying "take your time." and the ear is closed for it.
    internal(set) var nudging = false
    // The voice's own waits run on `clock` (tests inject one). Under `voiceOver` Retro's lines are `announce`d.
    // `said`: Retro's words this turn, so its voice heard back is never an answer. `interrupted`: the app left mid-turn.
    @ObservationIgnored var clock: any Clock<Duration> = ContinuousClock()
    @ObservationIgnored var voiceOver = false
    /// F339: the wait between Retro's voice ending and the ear opening (tests set zero).
    @ObservationIgnored var earTail: Duration = VoiceTiming.earOpensAfterVoice
    @ObservationIgnored var announce: (String) -> Void = { _ in }
    @ObservationIgnored var said: [String] = []
    @ObservationIgnored var nudged = false
    @ObservationIgnored var ahead = ReflectAhead()
    @ObservationIgnored var interrupted = false
    @ObservationIgnored var speaking: Task<Void, Never>?
    @ObservationIgnored var silence: Task<Void, Never>?
    @ObservationIgnored var pausing: Task<Void, Never>?

    /// Called once, after `finishQuestions()`, when every question is answered.
    @ObservationIgnored var onDone: () -> Void = {}
    /// Unsent words per question, so going back and forth never loses what was typed.
    @ObservationIgnored var drafts: [Key: String] = [:]
    /// The listen in progress; cancelled by mic off, back, finishing or the page leaving.
    @ObservationIgnored private var hearing: Task<Void, Never>?
    /// Counts listens, so a late event from a cancelled one never lands.
    @ObservationIgnored var turn = 0
    /// The page is on screen (`appear()` until `disappear()`): only then does it listen by itself.
    @ObservationIgnored var isOnScreen = false
    /// The person turned the mic off: later questions stay typed until the mic is tapped (QC-3 lead).
    @ObservationIgnored var prefersTyping = false
    /// Words carried in from the field when the mic was tapped: they lead what is heard.
    @ObservationIgnored var carried: [String] = []
    @ObservationIgnored var carriedSpoken = false
    @ObservationIgnored var spokenDraft: String?
    /// The ear in use for the question on screen.
    @ObservationIgnored var ear: (any Flows.Listening)?
    /// New questions open the ear by themselves. The page turns it off under VoiceOver: the question
    /// is read aloud as it opens (a real ear would hear it), so VoiceOver users start with the mic.
    @ObservationIgnored var autoListens = true

    /// ON-4a's offline frame (05b): the words are kept, nothing is lost.
    static let offlineLine = "you're offline. your answer is kept; we'll pick up here."

    /// An answer that wasn't kept while the phone is online, and a refused answer's question (the page opened on it
    /// with its words; the door refused them for good).
    static let refusedLine = "that one didn't go through. send it again?"

    /// This page's part of the first run's progress bar (the host may pass its own).
    let flowRange: ClosedRange<Double>
    /// The way back off the page's first question (the rest: back to connect); nil: none there.
    @ObservationIgnored var onBack: (() -> Void)?

    /// Called after each answer the seam kept, so a host can keep the words (the sample flow, FLOW.host).
    @ObservationIgnored var onAnswered: (Key, String) -> Void = { _, _ in }
    /// Opened by the next page's back (see `init`).
    @ObservationIgnored private let cameBack: Bool
    /// The seam's `finishQuestions()` already ran on an earlier pass of this first run (the host knows).
    @ObservationIgnored private let seamFinished: Bool
    /// The last answer that wasn't kept failed because the phone is offline.
    @ObservationIgnored private var failedOffline = false

    /// `kept`: words sent for these questions before this page opened (a host resuming after a relaunch):
    /// they count as answered, and going back shows them, exactly as this session's answers do.
    /// `cameBack`: the page opens because the next page's back chevron left it (ON-5 privacy, FLOW.edges):
    /// it opens on the last question with its words in the composer, as back between questions does, and
    /// does not finish at once on appearing (sent unchanged, the words move on again). `seamFinished`: the
    /// seam's `finishQuestions()` already ran for this first run, so finishing again only hands on.
    init(
        data: any Flows.FirstRun,
        part: Part = .whole,
        flowRange: ClosedRange<Double>? = nil,
        kept: [Key: String] = [:],
        cameBack: Bool = false,
        seamFinished: Bool = false,
        refused: [Key: String] = [:]
    ) {
        self.data = data
        self.part = part
        self.flowRange = flowRange ?? Self.flowProgress(for: part)
        self.cameBack = cameBack
        self.seamFinished = seamFinished
        let all = Self.asked(data.questions)
        questions = Array(all[part.range(of: all.count)])
        answers = kept
        let last = max(questions.count - 1, 0)
        index = cameBack ? last : Self.firstUnanswered(questions, answered: data.answeredKeys.union(kept.keys)) ?? last
        if cameBack, questions.indices.contains(index) {
            draft = kept[questions[index].key] ?? ""
        }
        // a refused answer: open on the first such question with its words, ready to send again
        if !cameBack, let at = questions.firstIndex(where: { refused[$0.key] != nil }), let words = refused[questions[at].key] {
            index = at
            draft = words
            failedKey = questions[at].key
            // every refused question keeps its words with it, not only the first
            for (key, text) in refused where key != questions[at].key {
                drafts[key] = text
            }
        }
    }

    // MARK: - Pure rules

    /// The questions to ask: unknown keys never are, and a key is asked once.
    static func asked(_ questions: [Flows.FirstRunQuestion]) -> [Flows.FirstRunQuestion] {
        var seen: Set<Key> = []
        return questions.filter { $0.key != .unknown && seen.insert($0.key).inserted }
    }

    /// The first question, in order, whose key isn't answered; nil when all are.
    static func firstUnanswered(_ questions: [Flows.FirstRunQuestion], answered: Set<Key>) -> Int? {
        questions.firstIndex { !answered.contains($0.key) }
    }

    /// The questions' share of the whole first run's bar: empty on the first question (F322, founder 16 Nov: "it
    /// should not be so far along before I've even answered the first question"; Paper p-J-0 drew 14%), about 41%
    /// on the last; privacy, connect and getting ready fill the rest. Never a step count.
    static let flowProgress: ClosedRange<Double> = 0 ... 0.41

    /// How far the whole-flow bar is filled on question `index` of `count`: the range's start on
    /// the first question, exactly its end on the last, and front-loaded between (change 38, F142):
    /// 1 - (1 - step/total)^n with `motion.progress.frontLoad` as n, so the first answers move the bar
    /// a lot and the later ones less.
    static func progress(index: Int, count: Int, in range: ClosedRange<Double> = flowProgress) -> Double {
        guard count > 1, index > 0 else { return range.lowerBound }
        // the last question is the range's end itself, with no rounding left over
        guard index < count - 1 else { return range.upperBound }
        let step = Double(index) / Double(count - 1)
        let eased = 1 - pow(1 - step, RNumber.motionProgressFrontLoad)
        return range.lowerBound + (range.upperBound - range.lowerBound) * eased
    }

    /// The composer after a send that wasn't kept: the failed words, then anything typed since.
    static func restored(failed: String, typed: String) -> String {
        if typed.isEmpty {
            return failed
        }
        return failed + " " + typed
    }

    // MARK: - What the page reads

    var question: Flows.FirstRunQuestion? {
        questions.indices.contains(index) ? questions[index] : nil
    }

    /// The words sent for the question on screen, this session.
    var answer: String? {
        question.flatMap { answers[$0.key] }
    }

    var canGoBack: Bool {
        index > 0 || onBack != nil
    }

    var progress: Double {
        Self.progress(index: index, count: questions.count, in: flowRange)
    }

    /// "step 3 of 5", for VoiceOver: counted over the whole first run's questions, whichever part this page asks.
    var stepLabel: String {
        "step \(min(offset + index + 1, total)) of \(total)"
    }

    /// What VoiceOver hears when another question replaces the one on screen (the send button
    /// vanishes with the words, so focus has nowhere to land): where you are, then the question.
    var announcement: String? {
        question.map { "\(stepLabel). \($0.text)" }
    }

    /// The failure line shows, while the question on screen holds words that weren't kept.
    var offline: Bool {
        failedKey != nil && failedKey == question?.key
    }

    /// What the failed question says: too long, offline (only when the phone is, DS-001), else that it didn't go through.
    var failureLine: String {
        if let key = question?.key, tooLongKey == key {
            return VoiceRules.tooLongLine
        }
        return failedOffline ? Self.offlineLine : Self.refusedLine
    }

    /// Answered (this session or before) or skipped this session: either way, not asked again now.
    var answered: Set<Key> {
        data.answeredKeys.union(answers.keys).subtracting(unkeptInChat).union(skippedKeys)
    }

    /// There is an ear to talk to (the sample's; live, once a recogniser lands).
    var canListen: Bool {
        question.flatMap { data.listening(for: $0.key) } != nil
    }

    /// The question's likely answers, as chips (Paper c:onboarding/quick-answers); usually none.
    var quickAnswers: [String] {
        question?.quickAnswers ?? []
    }

    /// A chip is chosen while its words are one of the field's comma-separated parts, so the field is
    /// the one truth: editing the words by hand chooses or clears chips too.
    func isChosen(_ chip: String) -> Bool {
        !runs(of: chip, in: Self.parts(of: draft)).isEmpty
    }

    /// Where `chip` stands in the field's parts. A chip's own words may hold a comma ("friends,
    /// family"), so a chip is a run of parts; the question's chips claim runs longest first and runs
    /// never overlap, so the "family" inside "friends, family" is not the "family" chip.
    private func runs(of chip: String, in parts: [String]) -> [Range<Int>] {
        Self.runs(of: quickAnswers.contains(chip) ? quickAnswers : quickAnswers + [chip], in: parts)[chip] ?? []
    }

    /// Every chip's runs in `parts` (case-insensitive), longest chips first (ties in the question's
    /// order, so the claim is deterministic), no run overlapping another.
    static func runs(of chips: [String], in parts: [String]) -> [String: [Range<Int>]] {
        var taken = Set<Int>()
        var found: [String: [Range<Int>]] = [:]
        let ordered = chips.enumerated()
            .sorted { (Self.parts(of: $0.element).count, $1.offset) > (Self.parts(of: $1.element).count, $0.offset) }
            .map(\.element)
        for chip in ordered {
            let words = Self.parts(of: chip)
            guard !words.isEmpty, words.count <= parts.count else { continue }
            var start = 0
            while start + words.count <= parts.count {
                let run = start ..< start + words.count
                let free = run.allSatisfy { !taken.contains($0) }
                if free, zip(parts[run], words).allSatisfy({ Self.same($0, $1) }) {
                    found[chip, default: []].append(run)
                    taken.formUnion(run)
                    start += words.count
                } else {
                    start += 1
                }
            }
        }
        return found
    }

    /// A chip's words and a part of the field match whatever their case ("Tech" from the keyboard).
    static func same(_ part: String, _ chip: String) -> Bool {
        part.caseInsensitiveCompare(chip) == .orderedSame
    }

    /// The field's answer split at commas, trimmed, empty parts dropped.
    static func parts(of text: String) -> [String] {
        text.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    // MARK: - Actions

    /// The page's `.task`: a person who has answered everything is done at once; otherwise the open
    /// question starts listening (when there is an ear and it hasn't been answered).
    func appear() async {
        // back from the next page: the person came to look, so the page stays until they send
        if !cameBack, Self.firstUnanswered(questions, answered: answered) == nil {
            await finish()
            return
        }
        isOnScreen = true
        micRefused = data.voiceRefused
        listenIfDue()
    }

    /// The page left the screen: the ear closes, and what was heard waits in the field.
    func disappear() {
        isOnScreen = false
        leaveConversation()
    }

    /// Mic off (the composer's corner while listening or thinking): stop, the words heard so far
    /// move into the field, and later questions stay typed until the mic is tapped.
    func typeInstead() {
        // only while listening: thinking, the answer is already on its way and decides what's next
        guard composer == .listening else { return }
        prefersTyping = true
        leaveConversation()
        // the spoken turn is over (also when Retro was still asking: its bar must not go on saying it speaks)
        step(.typed)
    }

    /// The mic (the composer's corner while typing): listen again. What was in the field counts as
    /// already heard, so the answer carries on from it.
    func talkInstead() {
        guard canListen, composer == .typing, !isSending, !isFinished else { return }
        prefersTyping = false
        interrupted = false
        carriedSpoken = spokenDraft == draft
        carried = draft.split(whereSeparator: \.isWhitespace).map(String.init)
        draft = ""
        showHeard([], pendingLast: false)
        listen()
        step(.keepListening)
    }

    /// Hands the words to the seam. Empty words are never sent; a send while one is on its way
    /// keeps its words in the composer. Saved: on to the next unanswered question (or done).
    /// Not kept: the words go back in the composer, the failure line shows, and it stays put.
    func send(_ text: String, given: Flows.FirstRunQuestion.Given = .typed) async {
        let words = joined(text.trimmingCharacters(in: .whitespacesAndNewlines))
        let given: Flows.FirstRunQuestion.Given = spokenDraft == text ? .voice : given
        guard let key = question?.key, !words.isEmpty, !isSending, !isFinished, !isReplying else {
            // nothing typed is ever dropped: the composer clears itself as it hands the words
            // over, and this runs in a later Task, so the refused words go back in front of it
            if !text.isEmpty {
                draft = Self.restored(failed: text, typed: draft)
            }
            return
        }
        if VoiceRules.isTooLong(words) {
            refuseTooLong(words, key: key)
            return
        }
        draft = ""
        noteAnswer(words, to: key)
        if answers[key] == words {
            // went back to look and sent the kept answer unchanged: move on, nothing to resend
            if failedKey == key {
                failedKey = nil
            }
            await advance(from: key)
            return
        }
        isSending = true
        let outcome = await data.answer(key, text: words, given: given)
        isSending = false
        switch outcome {
        case .saved:
            answers[key] = words
            onAnswered(key, words)
            drafts[key] = nil
            if failedKey == key {
                failedKey = nil
                tooLongKey = nil
            }
            if given == .voice || chat != nil, await reflectBack(words, on: key, spoken: given == .voice || composer == .thinking) {
                return // the person went on talking: the same answer carries on, and nothing moves yet
            }
            await advance(from: key)
        case let .failedKept(failure):
            failedOffline = failure.isOffline
            tooLongKey = nil
            failedKey = key
            failures += 1
            if question?.key == key {
                // a spoken answer that wasn't kept waits in the field, typed from here on
                heard = []
                composer = .typing
                draft = Self.restored(failed: takeBackAnswer(words, to: key, onScreen: true), typed: draft)
            } else {
                // the person moved while it was on its way: the words wait with their question
                drafts[key] = Self.restored(failed: takeBackAnswer(words, to: key, onScreen: false), typed: drafts[key] ?? "")
            }
        }
    }

    /// A chip tap (Paper MGZ-0, build notes "quick answers"): adds or removes its words in the field
    /// ("tech, markets"), and the composer types with the lit send. The ear closes (what it heard
    /// stays in the field, first). Never sends by itself.
    func toggle(_ chip: String) {
        // never while an answer is on its way: the words would land on a question being answered
        guard !isFinished, !isSending, question?.quickAnswers.contains(chip) == true else { return }
        // on or off as the person saw it before the tap: while listening the chips show off (the
        // field is empty), so a tap turns its chip on even when the ear already heard its words
        let wasChosen = composer == .typing && isChosen(chip)
        if composer != .typing {
            stopHearing()
        }
        var parts = Self.parts(of: draft)
        let found = runs(of: chip, in: parts)
        if wasChosen {
            // every run of it ("tech, Tech" typed by hand), so the chip really turns off
            for run in found.reversed() {
                parts.removeSubrange(run)
            }
        } else if found.isEmpty, Self.runs(of: [chip], in: parts)[chip] == nil {
            // never a duplicate: words already in the field that a longer chip claims ("friends,
            // family" holding "family") stay as they are; offering a comma chip beside the single
            // chips it is made of is a QC-1 question, not something a tap can untangle
            parts += Self.parts(of: chip)
        }
        draft = parts.joined(separator: ", ")
    }

    // MARK: - Private

    func advance(from key: Key) async {
        // every question answered finishes, even if the person went back while it was on its way
        guard let next = Self.firstUnanswered(questions, answered: answered) else {
            guard chat == nil || (question?.key == key && isOnScreen) else { return } // O.chat: they went back meanwhile: stay
            await finish()
            return
        }
        // moved while it was on its way: stay where they went
        guard question?.key == key else { return }
        move(to: next)
    }

    func move(to next: Int) {
        carried = []
        stopVoice()
        // words heard but not sent stay with their question, like typed ones
        stopHearing()
        if let key = question?.key {
            drafts[key] = draft.isEmpty ? nil : draft
        }
        index = next
        heard = []
        // unsent words first; otherwise this session's kept answer, so back is never a dead end
        draft = question.flatMap { drafts[$0.key] ?? answers[$0.key] } ?? ""
        listenIfDue()
    }

    private func finish() async {
        guard !isFinished else { return }
        isFinished = true
        stopHearing()
        // the seam was finished on an earlier pass (back from the next page): only hand on again. The first part
        // never finishes it: more questions follow privacy and connect
        if part.finishesSeam, !seamFinished {
            await data.finishQuestions()
        }
        onDone()
    }

    // MARK: - Listening

    /// A question never answered (this session or before) on screen with nothing typed listens by
    /// itself, unless the person chose typing.
    private func listenIfDue() {
        showQuestionInChat()
        // answered in this session or an earlier one (resume): never heard, and so never sent, again
        guard isOnScreen, autoListens, !prefersTyping, !isSending, let key = question?.key, !answered.contains(key), draft.isEmpty else { return }
        beginTurn()
    }

    func listen() {
        guard let key = question?.key, let ear = data.listening(for: key), !isFinished else { return }
        closeEar()
        turn += 1
        let current = turn
        composer = .listening
        self.ear = ear
        let stream = ear.listen()
        hearing = Task { [weak self] in
            for await event in stream {
                guard let self, turn == current, !Task.isCancelled else { return }
                await receive(event)
                // one answer per listen: leaving drops the stream, so the ear closes even if it stays open
                if event == .ended {
                    return
                }
            }
            guard let self, turn == current, !Task.isCancelled, heard.count == carried.count else { return }
            composer = .typing
            self.ear = nil
            // the ear closed without a word: refused (O6), or gone
            micRefused = data.voiceRefused
            step(.typed)
        }
    }

    func receive(_ event: Flows.Heard) async {
        switch event {
        case let .partial(texts):
            hear(texts)
        case let .timedOut(texts):
            let spoken = (carried.isEmpty || carriedSpoken) && draft.isEmpty
            showHeard(withoutOwnVoice(texts), pendingLast: false)
            step(.typed)
            stopHearing()
            if spoken {
                spokenDraft = draft
            }
        case .ended:
            hearing = nil
            // one answer per listen: a real recogniser may hold the mic until it is told
            ear?.stop()
            ear = nil
            let own = Array(heard.map(\.text).dropFirst(carried.count))
            showHeard(own, pendingLast: false)
            step(.accepted)
            // what the words ask for: a command ("skip", "go back", "repeat that") is done, not sent
            guard let answer = await take(VoiceRules.read(own)) else { return }
            let words = (carried + [answer]).filter { !$0.isEmpty }.joined(separator: " ")
            guard !words.isEmpty else {
                // nothing to send: with a voice it listens again; without, back to the field (never an empty answer)
                if relistenIfTalking() {
                    return
                }
                heard = []
                carried = []
                composer = .typing
                step(.typed)
                return
            }
            composer = .thinking
            await send(words, given: carried.isEmpty || carriedSpoken ? .voice : .typed)
            if composer == .thinking {
                // refused (sent while one was on its way, or after the end): the words are in the field
                composer = .typing
                heard = []
            }
        }
    }

    /// Stops the ear in use and the task reading it.
    func closeEar() {
        hearing?.cancel()
        hearing = nil
        ear?.stop()
        ear = nil
    }

    /// Closes the ear. Words heard while listening go into the field (nothing said is dropped);
    /// words already on their way (thinking) stay under the question until the seam answers.
    func stopHearing() {
        closeEar()
        turn += 1
        if composer == .listening, !heard.isEmpty {
            draft = Self.restored(failed: heardText, typed: draft)
            heard = []
        }
        carried = []
        composer = .typing
    }
}
