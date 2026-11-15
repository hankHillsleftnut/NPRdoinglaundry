//
//  YouModel.swift
//  V2.you · YO-1 and YO-2 are one tab page: at rest it shows the map and two rows; asking replaces them
//  in place with what was found (SCREEN-MAP row 83: "in place"; clearing the field goes back to rest).
//  One phase enum; the query, "only what's certain" and the cited row being shown live beside it.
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

    private(set) var phase: Phase = .rest
    private(set) var restState: Flows.YouState<Flows.YouAtRest> = .loading
    private(set) var nodeState: Flows.YouState<Flows.Node> = .loading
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
    private static let debounce: Duration = .milliseconds(600)

    init(data: any YouData, nodeRefs: [String: Flows.NodeRef] = [:], showsAsk: Bool = true, now: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.data = data
        self.now = now
        self.nodeRefs = nodeRefs
        self.showsAsk = showsAsk
    }

    func load() async {
        restState = await data.atRest()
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
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        guard mine == submission, !task.isCancelled, !Task.isCancelled, !data.isStopped else { return }
        searchTask = nil
        inFlightQuestion = nil
        switch result {
        case let .success(answer): phase = .answered(answer)
        case let .failure(failure):
            guard failure != .signedOut else { return }
            phase = .failed(failure, previous: previous)
        }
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
