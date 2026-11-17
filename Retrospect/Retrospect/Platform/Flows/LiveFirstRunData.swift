//
//  LiveFirstRunData.swift
//  FR.b1.data: the first run's live seam. The questions page reads it exactly as it reads the sample
//  (`Flows.FirstRun`); nothing on screen changes. It asks only the questions whose key the answers door
//  accepts today (`OnboardingAnswer.QuestionKey(flow:)`): `struggle` is kept out until BE.struggle is
//  deployed (FR.b2), so no answer can be refused for its key and lost. An answer is kept on the phone
//  and queued in one write through the outbox (`.saved`); a write that fails keeps the words on screen
//  (`.failedKept`). `finishQuestions` queues `complete`, which the outbox sends after every answer; when
//  the door answers, the session keeps the new access state (`member`). After `stop()` (sign-out) it
//  reads and writes nothing: the next person never sees this person's words.
//
import Foundation
import Observation
import UIKit

@MainActor
@Observable
final class LiveFirstRunData: Flows.FirstRun {
    /// An answer longer than this (UTF-16 units, after trimming) is refused on the phone; the door's limit (contract 01 §4).
    static let longestAnswer = 8000

    let questions: [Flows.FirstRunQuestion]
    private(set) var answeredKeys: Set<Flows.QuestionKey> = []
    /// The words kept on this phone for each question answered (resume shows them, the recap reads them). Never logged.
    private(set) var kept: [Flows.QuestionKey: String] = [:]
    /// Questions whose answer the door refused for good, with the words to send again. They are not in `answeredKeys` or `kept`.
    private(set) var refused: [Flows.QuestionKey: String] = [:]
    /// The kept answers have been read from the store (`open()`); until then `answeredKeys` is empty.
    private(set) var isLoaded = false
    /// The last read of the kept answers failed: not loaded, and never "no answers"; `open()` again is the retry.
    private(set) var readFailed = false
    /// `finishQuestions` queued `complete` (or found it queued or sent already).
    private(set) var completeQueued = false
    /// The door answered `complete`: the person is a member.
    private(set) var isComplete = false

    @ObservationIgnored private let outbox: Store.Outbox
    @ObservationIgnored private let listening: LiveListening?
    /// Retro's voice while the ear is live (WK.onboarding-voice).
    @ObservationIgnored private let speaker: (any Platform.Speech.Speaking)?
    /// The reflect door; nil without a client (tests).
    @ObservationIgnored private let reflector: (@Sendable (String, String) async -> String?)?
    @ObservationIgnored private let setAccess: @Sendable (Session.AccessState) async -> Void
    /// Where the session says the account stands now; nil when not signed in.
    @ObservationIgnored private let accessNow: @Sendable () async -> Session.AccessState?
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var completionWatch: Task<Void, Never>?
    @ObservationIgnored private var refusalWatch: Task<Void, Never>?
    /// Every kept answer, refused ones too; `kept`, `refused` and `answeredKeys` are split from it.
    @ObservationIgnored private var allWords: [Flows.QuestionKey: String] = [:]
    @ObservationIgnored private var refusedKeys: Set<Flows.QuestionKey> = []
    /// After `stop()` nothing more is read, written or shown.
    @ObservationIgnored private var stopped = false
    /// An `open()` is running: a second one (a quick second "try again") returns, so a late read can't land over the first.
    @ObservationIgnored private var opening = false

    init(
        outbox: Store.Outbox,
        questions: [Flows.FirstRunQuestion] = Flows.FirstRunQuestion.core,
        setAccess: @escaping @Sendable (Session.AccessState) async -> Void,
        accessNow: @escaping @Sendable () async -> Session.AccessState? = { nil },
        now: @escaping @Sendable () -> Date = { Date() },
        listening: LiveListening? = nil,
        voice: (any Platform.Speech.Speaking)? = nil,
        reflect: (@Sendable (String, String) async -> String?)? = nil
    ) {
        self.outbox = outbox
        self.questions = Self.asked(questions)
        self.setAccess = setAccess
        self.accessNow = accessNow
        self.now = now
        self.listening = listening
        speaker = voice
        reflector = reflect
    }

    /// The seam on the person's outbox and session (built by `AppEnvironment` with the stack). The access state
    /// is written for `userID` only: a receipt landing after someone else signed in changes nothing.
    convenience init(
        outbox: Store.Outbox, session: Session.Manager, userID: String,
        questions: [Flows.FirstRunQuestion] = Flows.FirstRunQuestion.core, listening: LiveListening? = nil,
        voice: (any Platform.Speech.Speaking)? = nil, reflect: (@Sendable (String, String) async -> String?)? = nil
    ) {
        self.init(
            outbox: outbox, questions: questions,
            setAccess: { await session.setAccess($0, for: userID) },
            accessNow: {
                guard case let .signedIn(id, access) = await session.state, id == userID else { return nil }
                return access
            },
            listening: listening, voice: voice, reflect: reflect
        )
    }

    /// The questions the door accepts, in order: one whose key it refuses is not asked (never sent, never lost).
    nonisolated static func asked(_ questions: [Flows.FirstRunQuestion]) -> [Flows.FirstRunQuestion] {
        questions.filter { Backend.Endpoints.OnboardingAnswer.QuestionKey(flow: $0.key) != nil }
    }

    /// Reads the answers kept on this phone (resume starts after them) and starts listening for `complete`
    /// landing. Called once when the stack opens, and again by the retry page; one runs at a time. A host may await it
    /// before showing the questions.
    func open() async {
        guard !stopped, !opening else { return }
        opening = true
        defer { opening = false }
        await listenForCompletion()
        guard !stopped else { return }
        listenForRefusals()
        guard !isLoaded else { return }
        guard let read = await readKept() else {
            // a failed read is not "no answers": the questions stay closed (a person past question 1 must not restart and overwrite)
            if !stopped {
                readFailed = true
            }
            return
        }
        guard !stopped else { return }
        readFailed = false
        let (rows, sent, refusedNow) = (read.words, read.sent, read.refused)
        allWords = rows
        // known before `isLoaded`, so the page never sees a refused answer as accepted
        refusedKeys = Set(refusedNow.compactMap(Flows.QuestionKey.init(rawValue:)))
        splitRefused()
        if sent {
            completeQueued = true
            isComplete = true
        }
        isLoaded = true
        // not under VoiceOver: Retro's lines are announcements there, so nobody would hear the audio (review L5)
        if !sent, !UIAccessibility.isVoiceOverRunning {
            // F338: questions are ahead, so their audio is fetched now (the next one first), before the page opens
            let ahead = questions.filter { rows[$0.key] == nil }.map(\.text)
            voice?.prepare(Array(ahead.prefix(1)))
            voice?.prepare(ahead + VoiceRules.spokenLines)
        }
        // `complete` landed but its receipt was never heard (killed between the send and the listener): the door made
        // the person a member, so the session says so now rather than at its next refresh
        if sent, await accessNow() == .approved, !stopped {
            await setAccess(.member)
        }
    }

    /// Starts listening for `complete` landing, once. Registered before the reads in `open()`, so a `complete` left from the
    /// last session that lands while they run (the outbox may already be draining) is heard: the stream replays nothing.
    private func listenForCompletion() async {
        guard completionWatch == nil else { return }
        let completions = await outbox.completions()
        guard !stopped, completionWatch == nil else { return }
        completionWatch = Task { [weak self] in
            for await access in completions {
                guard let self, !stopped else { return }
                isComplete = true
                await setAccess(access)
            }
        }
    }

    /// Starts watching for refused answers, once (the stream starts with the current set, then follows every change).
    private func listenForRefusals() {
        guard refusalWatch == nil else { return }
        let refusals = outbox.firstRunRefusals()
        refusalWatch = Task { [weak self] in
            for await keys in refusals {
                guard let self, !stopped else { return }
                refusedKeys = Set(keys.compactMap(Flows.QuestionKey.init(rawValue:)))
                if isLoaded {
                    splitRefused()
                }
            }
        }
    }

    /// A refused question leaves `answeredKeys` and `kept`; its words wait in `refused`.
    private func splitRefused() {
        let split = allWords.filter { refusedKeys.contains($0.key) }
        refused = split
        kept = allWords.filter { split[$0.key] == nil }
        answeredKeys = Set(kept.keys)
    }

    private struct KeptRead {
        let words: [Flows.QuestionKey: String]
        let sent: Bool
        let refused: Set<String>
    }

    private func readKept() async -> KeptRead? {
        do {
            return try await KeptRead(words: outbox.firstRunAnswers(), sent: outbox.isCompleteSent(), refused: outbox.refusedKeysNow())
        } catch {
            return nil
        }
    }

    /// The person signed out: nothing more is read or written, and no late receipt changes the session.
    func stop() {
        stopped = true
        listening?.stop()
        speaker?.stop()
        completionWatch?.cancel()
        completionWatch = nil
        refusalWatch?.cancel()
        refusalWatch = nil
    }

    // MARK: Flows.FirstRun

    func listening(for _: Flows.QuestionKey) -> (any Flows.Listening)? {
        guard !stopped, let listening, listening.availability == .available else { return nil }
        return listening
    }

    /// Retro speaks only while there is an ear to answer it (a typed first run stays quiet).
    var voice: (any Platform.Speech.Speaking)? {
        stopped || listening?.availability != .available ? nil : speaker
    }

    var voiceRefused: Bool {
        listening?.isRefused ?? false
    }

    func reflect(question: String, answer: String) async -> String? {
        guard !stopped, let reflector else { return nil }
        return await reflector(question, answer)
    }

    func answer(_ key: Flows.QuestionKey, text: String, given: Flows.FirstRunQuestion.Given) async -> Flows.AnswerOutcome {
        guard !stopped else { return .failedKept(.signedOut) }
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // everything the door refuses (profile.ts AnswerCreateBody): a key it doesn't accept, a skip (never sent: no skip, founder
        // rule), no words, too many, a NUL. Refused here, so no row can ever dead-letter for it.
        guard let doorKey = Backend.Endpoints.OnboardingAnswer.QuestionKey(flow: key), given != .skipped, !words.isEmpty,
              words.utf16.count <= Self.longestAnswer, !words.contains("\u{0}")
        else { return .failedKept(.invalid) }
        do {
            try await outbox.enqueueAnswer(key: key, doorKey: doorKey, text: words, given: .init(flow: given), createdAt: now())
        } catch {
            return .failedKept(.unknown)
        }
        guard !stopped else { return .failedKept(.signedOut) }
        // a new row is queued for the key: the refusal ends here, the stream confirms it
        allWords[key] = words
        refusedKeys.remove(key)
        splitRefused()
        return .saved
    }

    func finishQuestions() async {
        guard !stopped, await (try? outbox.enqueueComplete()) != nil, !stopped else { return }
        completeQueued = true
    }
}
