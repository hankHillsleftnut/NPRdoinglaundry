//
//  YouModel.swift
//  V2.you · YO-1 and YO-2 are one tab page: at rest it shows the map and two rows; asking replaces them
//  in place with what was found (SCREEN-MAP row 83: "in place"; clearing the field goes back to rest).
//  One phase enum; the query, "only what's certain" and the cited row being shown live beside it.
//  Y.live-steps (change 17, F110): while an answer is out, `search` says what is happening and holds the
//  sources found so far. The words are honest: a number is shown only when the server gave it (how many
//  sources the fast list found); the stages ("reading…", "writing…") move on a clock, because the server
//  does not report them yet, and they never carry a made-up count.
//
import Foundation

@MainActor
@Observable
final class YouModel {
    enum Phase: Equatable, CustomStringConvertible, CustomDebugStringConvertible {
        case rest
        /// Waiting for the answer; a re-ask keeps the answer before it on screen (only clearing brings the
        /// map back). Nothing is drawn for waiting; the sample answers at once.
        case asking(previous: Flows.Answer?)
        case answered(Flows.Answer)
        case failed(Flows.Failure, previous: Flows.Answer?)
        var description: String {
            switch self {
            case .rest: "rest"
            case .asking: "asking"
            case .answered: "answered"
            case .failed: "failed"
            }
        }

        var debugDescription: String {
            description
        }
    }

    /// What the page says and shows while an answer is being written.
    struct Search: Equatable {
        enum Stage: Int, Comparable {
            case looking, reading, writing, stillWriting

            static func < (lhs: Self, rhs: Self) -> Bool {
                lhs.rawValue < rhs.rawValue
            }
        }

        var stage: Stage = .looking
        /// The sources found so far; nil until the fast list answers (or for good, if it fails).
        var found: [Flows.SourceResult]?

        /// "found 12 · reading…": the one line under the field.
        var line: String {
            Self.line(stage, found: found?.count)
        }

        /// The most the fast list returns: at that many, it found "the 15 closest", not "15".
        static let most = 15

        static func line(_ stage: Stage, found: Int?) -> String {
            let doing = switch stage {
            case .looking: "looking through your notes…"
            case .reading: "reading…"
            case .writing: "writing…"
            case .stillWriting: "still writing…"
            }
            guard let found, stage > .looking else { return doing }
            // nothing close to the question as asked; the answer's wider search may still find something
            guard found > 0 else { return "still looking…" }
            return "found \(found == most ? "the \(most) closest" : String(found)) · \(doing)"
        }
    }

    /// When the stages move on, measured from pressing search: reading by 2 s (sooner if the sources
    /// arrive), writing 2.5 s after that, "still" 10 s after that. Guesses at the server's pace (search
    /// about 1 to 2 s, then the writer), so the words are stages only.
    static let stagePauses: [(Search.Stage, Duration)] = [(.reading, .seconds(2)), (.writing, .milliseconds(2500)), (.stillWriting, .seconds(10))]

    private(set) var phase: Phase = .rest
    /// Non-nil exactly while a question is out.
    private(set) var search: Search?
    private(set) var restState: Flows.YouState<Flows.YouAtRest> = .loading
    private(set) var nodeState: Flows.YouState<Flows.Node> = .loading
    /// F256: the map's orb labels, from the areas Retro already holds (YO-5), at most one per orb.
    /// Empty until they are known; the orbs are drawn the same either way, so nothing moves.
    private(set) var mapLabels: [String] = []
    let nodeRefs: [String: Flows.NodeRef]
    let showsAsk: Bool
    var atRest: Flows.YouAtRest {
        restState.value ?? .init(questionAbout: nil)
    }

    var query = ""
    /// "only what's certain": hides the guess line and the sources that only back it.
    var onlyCertain = false
    /// The node in the sheet (YO-4); kept while the sheet closes so its content doesn't vanish mid-motion.
    private(set) var node: Flows.Node?
    /// The sheet is up.
    var sheetOpen = false
    /// Counts submissions (and clears): only the answer to the latest one may land, even when the same
    /// words were asked twice.
    private var submission = 0
    private let data: any YouData
    private let now: () -> ContinuousClock.Instant
    private var lastSubmittedAt: ContinuousClock.Instant?
    private var submittedQuestion: String?
    private var inFlightQuestion: String?
    private var searchTask: Task<Result<Flows.Answer, Flows.Failure>, Never>?
    private var progressTasks: [Task<Void, Never>] = []
    private let pause: @Sendable (Duration) async throws -> Void
    private static let debounce: Duration = .milliseconds(600)

    init(
        data: any YouData,
        nodeRefs: [String: Flows.NodeRef] = [:],
        showsAsk: Bool = true,
        now: @escaping () -> ContinuousClock.Instant = { .now },
        pause: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.data = data
        self.now = now
        self.pause = pause
        self.nodeRefs = nodeRefs
        self.showsAsk = showsAsk
        // F256: a page built again starts from what the seam already holds, so its first frame is its
        // last: no "loading", no rows arriving under a drawn map
        if let held = data.heldAtRest {
            restState = .content(held)
        }
        if nodeRefs.isEmpty, let known = data.heldWhatIKnow {
            mapLabels = Self.mapLabels(known)
        }
    }

    func load() async {
        restState = await data.atRest()
        // the sample's named orbs keep Paper's names; the live map is labelled by the areas Retro holds
        guard nodeRefs.isEmpty else { return }
        if let known = await data.whatIKnow().value {
            mapLabels = Self.mapLabels(known)
        }
    }

    /// The orbs on the map: how many labels it can carry.
    static let mapOrbs = 4

    /// F256: the map's labels, from real data only: the areas Retro knows most about (most answers
    /// first, Retro's own order on a tie), each in a word or two. Areas with nothing known yet and
    /// "other" are left out, so an orb is never labelled with something empty. Categories only:
    /// never a person's name.
    static func mapLabels(_ known: Flows.WhatIKnow) -> [String] {
        let ranked = known.areas.enumerated()
            .filter { !$0.element.answers.isEmpty }
            .sorted { lhs, rhs in
                lhs.element.answers.count != rhs.element.answers.count
                    ? lhs.element.answers.count > rhs.element.answers.count
                    : lhs.offset < rhs.offset
            }
        return Array(ranked.compactMap { mapLabel($0.element) }.prefix(mapOrbs))
    }

    /// A word or two for an area beside its orb (the area's full title is YO-5's heading).
    static func mapLabel(_ area: Flows.KnownArea) -> String? {
        switch Backend.You.AreaID(rawValue: area.id) {
        case .who: "who you are"
        case .want: "what you want"
        case .do: "your days"
        case .attention: "attention"
        case .people: "your people"
        case .how: "how you work"
        case .inTheWay: "in the way"
        case .speak: "how you speak"
        case .unknown: nil
        // an area the brain names that this build doesn't know: its own title, if short enough
        case nil: area.title.count <= 14 ? area.title : nil // literal-ok: a label's longest
        }
    }

    /// Only a real ref can open a node; the map door is not mounted in this bite.
    func openNode(ref: Flows.NodeRef) async {
        nodeRef = ref
        nodeRequest += 1
        let mine = nodeRequest
        nodeState = .loading
        node = nil
        sheetOpen = true
        let state = await data.node(ref)
        guard mine == nodeRequest else { return }
        nodeState = state
        node = state.value
    }

    private var nodeRequest = 0
    private var nodeRef: Flows.NodeRef?

    func retryNode() async {
        guard let nodeRef else { return }
        await openNode(ref: nodeRef)
    }

    /// "still true": kept, and the sheet closes.
    func answer(_ answer: Flows.NodeAnswer) async {
        // once: the sheet stays tappable while it closes, so a second tap must not send it again
        // a kept belief can still be called wrong, but "still true" is not sent twice
        guard let node, node.canConfirm, !(node.confirmed && answer == .stillTrue), sheetOpen else { return }
        sheetOpen = false
        let mine = nodeRequest
        if await !data.answer(answer, node: node.id), mine == nodeRequest {
            // the word was not kept: the sheet comes back, the belief unmarked (unless another node opened meanwhile)
            sheetOpen = true
        }
    }

    /// Asks the field's words; an empty field asks nothing.
    func ask() async {
        let question = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        let instant = now()
        guard inFlightQuestion != question,
              lastSubmittedAt.map({ $0.duration(to: instant) >= Self.debounce }) ?? true
        else { return }
        await submit(question, at: instant)
    }

    private func submit(_ question: String, at instant: ContinuousClock.Instant) async {
        let previous = answer
        searchTask?.cancel()
        onlyCertain = false
        submission += 1
        let mine = submission
        lastSubmittedAt = instant
        submittedQuestion = question
        inFlightQuestion = question
        phase = .asking(previous: previous)
        let data = data
        let task = Task { await data.ask(question) }
        searchTask = task
        follow(question, submission: mine)
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        guard mine == submission else { return }
        searchTask = nil
        inFlightQuestion = nil
        stopFollowing()
        guard !task.isCancelled, !Task.isCancelled, !data.isStopped else {
            phase = previous.map(Phase.answered) ?? .rest
            return
        }
        switch result {
        case let .success(answer): phase = .answered(answer)
        case let .failure(failure):
            guard failure != .signedOut else { return }
            phase = .failed(failure, previous: previous)
        }
    }

    /// Starts what the page shows while `question` is out: the words at once, the sources found so far
    /// when the fast list answers, and the stages on the clock. Only the latest submission may change it.
    private func follow(_ question: String, submission mine: Int) {
        stopFollowing()
        search = Search()
        let data = data
        let pause = pause
        progressTasks = [
            Task { [weak self] in
                let found = await data.found(question)
                guard let self, !Task.isCancelled, mine == submission, search != nil, let found else { return }
                search?.found = found
                advance(to: .reading)
            },
            Task { [weak self] in
                for (stage, wait) in Self.stagePauses {
                    guard await (try? pause(wait)) != nil, let self, !Task.isCancelled, mine == submission else { return }
                    advance(to: stage)
                }
            },
        ]
    }

    /// Stages only move forward.
    private func advance(to stage: Search.Stage) {
        if let now = search?.stage, now < stage {
            search?.stage = stage
        }
    }

    private func stopFollowing() {
        for task in progressTasks {
            task.cancel()
        }
        progressTasks = []
        search = nil
    }

    /// PW.everyone: the question just asked was refused for want of a plan (contract 01 §8).
    var needsPlan: Bool {
        if case let .failed(failure, _) = phase {
            return failure.kind == .subscriptionRequired
        }
        return false
    }

    /// PW.everyone: a plan was confirmed, so the question that was refused is asked again, as it was typed.
    func askAgainAfterPlan() async {
        guard needsPlan, let question = submittedQuestion else { return }
        await submit(question, at: now())
    }

    func retry() async {
        guard case let .failed(failure, _) = phase, failure.canRetrySearch,
              let question = submittedQuestion else { return }
        await submit(question, at: now())
    }

    /// The field was emptied (× or by hand): back to the map.
    func clear() {
        searchTask?.cancel()
        searchTask = nil
        stopFollowing()
        inFlightQuestion = nil
        submittedQuestion = nil
        lastSubmittedAt = nil
        query = ""
        onlyCertain = false
        submission += 1
        phase = .rest
    }

    /// The answer on screen: the latest, or the one before while a new question is out (only clearing
    /// brings the map back).
    var answer: Flows.Answer? {
        switch phase {
        case .rest: nil
        case let .failed(_, previous): previous
        case let .asking(previous): previous
        case let .answered(answer): answer
        }
    }

    /// The search column is up: a question is out, or an answer is on screen.
    var showsResults: Bool {
        search != nil || answer != nil
    }

    /// Everything a search changes on the page, as one value to animate on.
    struct Step: Equatable {
        let line: String?
        let rows: [String]
        let numbered: Int
        let answered: Bool
        let failed: Bool
    }

    var step: Step {
        var failed = false
        if case .failed = phase {
            failed = true
        }
        return Step(line: search?.line, rows: rows.map(\.id), numbered: rows.count { $0.number != nil }, answered: shownAnswer != nil, failed: failed)
    }

    /// What the page draws as the answer: nothing while a question is out (the page shows the search
    /// then, not the answer to the question before).
    var shownAnswer: Flows.Answer? {
        search == nil ? answer : nil
    }

    /// The rows the page draws: the sources found so far while a question is out, then the answer's.
    var rows: [Flows.SourceResult] {
        if let search {
            return search.found ?? []
        }
        return sources
    }

    /// The second line, unless it is a guess and only what's certain is on.
    var secondLine: [Flows.Cited]? {
        guard let answer, let line = answer.secondLine else { return nil }
        return answer.secondLineIsGuess && onlyCertain ? nil : line
    }

    var sources: [Flows.SourceResult] {
        guard let answer else { return [] }
        return onlyCertain ? answer.sources.filter { !$0.backsGuessOnly } : answer.sources
    }

    /// The switch is offered only when there is a guess to hide.
    var offersOnlyCertain: Bool {
        answer?.secondLineIsGuess == true
    }

    /// "hides the 1 guess" (the answer has one guess line).
    static let onlyCertainSubline = "hides the 1 guess"
}
