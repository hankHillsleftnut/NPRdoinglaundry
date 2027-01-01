//
//  SampleYou.swift
//  V2.you: the You tab's sample, word for word as Paper draws it (YO-1 1G5Y-0, YO-2 1G8E-0 and K24-0, YO-3 1GAS-0, YO-5 1SZX-0). Dark: only the launcher
//  reads it. The live answers come from the brain later (the attach phase); nothing here persists.
//  Sandbox (founder 27 Oct): debug builds only, never in the product.
//
import Foundation

#if DEBUG
@MainActor
final class SampleYou: YouData {
    enum Scenario {
        case content, offline, failed, spent
        /// PW.everyone: the page loads, and asking needs a plan.
        case needsPlan
        /// Y.live-steps: the answer never comes (for filming the wait), with or without the fast list.
        case held(found: Bool)
        /// The fast list after about a second, the answer after about five: a search at a real pace.
        case paced
        /// F256: YO-1 as the live tab opens it: no named orbs, the rows' data after 1.2 s and the
        /// areas (the map's labels) after 1.6 s, with the founder's sources (4 connected, 4 need you).
        case liveRest
    }

    private let scenario: Scenario
    init(scenario: Scenario = .content) { self.scenario = scenario }

    private func state<T>(_ value: T) -> Flows.YouState<T> {
        switch scenario {
        case .content, .held, .paced, .liveRest, .needsPlan: .content(value)
        case .offline: .offline(nil)
        case .failed: .failed(.server)
        case .spent: .failed(.spent(retryAfter: 3600))
        }
    }

    func atRest() async -> Flows.YouState<Flows.YouAtRest> {
        guard case .liveRest = scenario else { return state(Flows.YouAtRest(questionAbout: "sam")) }
        try? await Task.sleep(for: .milliseconds(1200))
        return .content(Self.liveAtRest)
    }

    /// F256: the live tab's rest: no waiting question, four sources connected and four needing you.
    static let liveAtRest = Flows.YouAtRest(
        questionAbout: nil,
        sources: (1 ... 8).map { Flows.SourceSummary(name: "source \($0)", status: $0 <= 4 ? .connected : .needsYou) }
    )

    /// "when do i sleep best?" (any case, with or without the ?) finds Paper's answer; anything else
    /// finds nothing, as K24-0 draws it.
    func ask(_ question: String) async -> Result<Flows.Answer, Flows.Failure> {
        switch scenario {
        case .content, .liveRest: return .success(Self.answer(to: question))
        case .offline: return .failure(.offline)
        case .failed: return .failure(.server)
        case .spent: return .failure(.spent(retryAfter: 3600))
        case .needsPlan: return .failure(.subscriptionRequired)
        case .held:
            try? await Task.sleep(for: .seconds(3600))
            return .failure(.signedOut)
        case .paced:
            try? await Task.sleep(for: .milliseconds(5200))
            return Task.isCancelled ? .failure(.signedOut) : .success(Self.answer(to: question))
        }
    }

    static func answer(to question: String) -> Flows.Answer {
        asksSleep(question) ? sleepAnswer : (asksMove(question) ? moveAnswer : nothingFound)
    }

    /// The fast list: only the move question has one drawn.
    func found(_ question: String) async -> [Flows.SourceResult]? {
        switch scenario {
        case .held(found: true): return Self.asksMove(question) ? Self.moveFound : []
        case .paced:
            try? await Task.sleep(for: .milliseconds(900))
            return Task.isCancelled ? nil : (Self.asksMove(question) ? Self.moveFound : [])
        case .content, .offline, .failed, .spent, .needsPlan, .held, .liveRest: return nil
        }
    }

    /// Every named orb opens the one person Paper draws (priya, 1GC2-0): the map's names and the sheet's
    /// don't match in Paper (YO-D3).
    func node(_ ref: Flows.NodeRef) async -> Flows.YouState<Flows.Node> {
        guard ref == Self.priya.ref else { return .failed(.gone) }
        // the live flow's words: "still true" keeps it, "not right" reopens on its own line
        switch answered[Self.priya.id] {
        case .stillTrue: return state(Self.priya.confirming)
        case .notRight: return .failed(.saidNotRight)
        case nil: return state(Self.priya)
        }
    }

    @discardableResult
    func answer(_ answer: Flows.NodeAnswer, node id: String) async -> Bool {
        answered[id] = answer
        answerCount += 1
        return true
    }

    /// How many answers were sent (sample memory only).
    private(set) var answerCount = 0

    /// What you answered, by node (sample memory only).
    private(set) var answered: [String: Flows.NodeAnswer] = [:]

    /// YO-4 as drawn (1GC2-0).
    static let priya = Flows.Node(
        id: "person-priya",
        ref: .init(kind: "person", id: "person-priya"), confirmed: false, canConfirm: true,
        kind: "person",
        name: "priya",
        belief: "a close colleague. you come back lighter after time with her.",
        meta: "fairly sure · from 5 things · moved last week",
        restsOn: [
            .init(id: "e1", kind: .yourWords, meta: "12 oct · your words", words: "\"coffee with priya, felt lighter\""),
            .init(id: "e2", kind: .yourWords, meta: "16 oct · your words", words: "\"the demo with priya went well\""),
            .init(id: "e3", kind: .calendar, meta: "18 oct · calendar", words: "lunch with priya, an hour"),
        ],
        linked: ["work", "ship the first version"]
    )

    static let sleepQuestion = "when do i sleep best?"
    /// A question nothing answers, for the launcher's `nothing` state (sample words, not drawn).
    static let unansweredQuestion = "how is my sister doing?"

    static func asksSleep(_ question: String) -> Bool {
        let plain = question.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: "?")))
        return plain == "when do i sleep best"
    }

    /// YO-2 as drawn (1G9Y-0, 1G97-0): two cited findings, one guess, three sources; only the journal
    /// source has a page (YO-3).
    static let sleepAnswer = Flows.Answer(
        kind: .found,
        headline: [.init("after days you run", source: 1), .init(", and when work stops before 9", source: 2), .init(".")],
        secondLine: [.init("a guess: weekends help less than you think", source: 3), .init(".")],
        secondLineIsGuess: true,
        sources: [
            .init(id: "health:sleep", number: 1, title: "you slept 40 min longer after a run", meta: "health · oct 2026", symbol: "heart"),
            .init(
                id: "entry:" + sleepEntry.id, number: 2, title: "\"stopped at 8, slept like a rock\"", meta: "your note · oct 2026",
                symbol: "pencil", open: .entry(id: sleepEntry.id)
            ),
            .init(
                id: "calendar:weekends",
                number: 3,
                title: "no early events, no better sleep",
                meta: "calendar · oct 2026",
                symbol: "calendar",
                backsGuessOnly: true
            ),
        ]
    )

    /// c:answer/abstained (K24-0): it says so and doesn't guess, then the closest thing.
    static let nothingFound = Flows.Answer(
        kind: .abstained,
        headline: [.init("nothing you've said answers this yet.")],
        secondLine: [.init("the closest: you mentioned your sister twice in october, both about the move.")],
        secondLineIsGuess: false,
        sources: []
    )

    func source(kind _: String, id: String) async -> Flows.YouState<Flows.SourceEntry> {
        id == Self.sleepEntry.id ? state(Self.sleepEntry) : (Self.documents.first { $0.id == id }.map(state) ?? .failed(.gone))
    }

    /// YO-3 as drawn (1GAS-0): the journal entry behind source 2 of "when do i sleep best?".
    static let sleepEntry = Flows.SourceEntry(
        id: "entry-14-oct",
        words: "went to bed at 10 for once. woke up before the alarm and actually wanted to run.",
        meta: "tue 14 oct · 7:40 · written · read",
        read: true,
        supports: [
            Flows.Supported(id: "sleep-best", title: "you sleep best after days you run", kind: .knowledge),
            Flows.Supported(id: "goal-midnight", title: "sleep before midnight", kind: .goal(id: "sleep-before-midnight")),
        ]
    )

    func whatIKnow() async -> Flows.YouState<Flows.WhatIKnow> {
        guard case .liveRest = scenario else { return state(Self.whatIKnow) }
        try? await Task.sleep(for: .milliseconds(1600))
        return .content(Self.liveWhatIKnow)
    }

    /// F256: YO-5 in the brain's own areas (live ids), so the map's labels are the live ones.
    static let liveWhatIKnow = Flows.WhatIKnow(
        changedThisWeek: nil,
        areas: [
            Flows.KnownArea(id: "who", title: "who you are", answers: [], quietLine: "i'm still getting to know you."),
            Flows.KnownArea(id: "want", title: "what you want", answers: Array(whatIKnow.areas[0].answers.prefix(1)), quietLine: nil),
            Flows.KnownArea(id: "do", title: "what you do", answers: whatIKnow.areas[0].answers + whatIKnow.areas[1].answers, quietLine: nil),
            Flows.KnownArea(id: "attention", title: "where your attention goes", answers: whatIKnow.areas[1].answers, quietLine: nil),
            Flows.KnownArea(id: "people", title: "the people around you", answers: whatIKnow.areas[0].answers, quietLine: nil),
            Flows.KnownArea(id: "how", title: "how you work", answers: whatIKnow.areas[0].answers, quietLine: nil),
        ]
    )

    /// YO-5 as drawn: two answers moved this week; work (two answers), health (one), family (quiet).
    static let whatIKnow = Flows.WhatIKnow(
        changedThisWeek: 2,
        areas: [
            Flows.KnownArea(
                id: "work",
                title: "work",
                answers: [
                    Flows.KnownAnswer(
                        id: "drives",
                        question: "what drives you most?",
                        answer: "building things people use.",
                        howSure: .init(words: "fairly sure", level: 3),
                        restsOn: 9
                    ),
                    Flows.KnownAnswer(
                        id: "works-best",
                        question: "when do you work best?",
                        answer: "early, before anyone is online.",
                        howSure: .init(words: "very sure", level: 4),
                        restsOn: 14
                    ),
                ],
                quietLine: nil
            ),
            Flows.KnownArea(
                id: "health",
                title: "health",
                answers: [
                    Flows.KnownAnswer(
                        id: "sleep",
                        question: "what helps you sleep?",
                        answer: "running, and stopping work before 9.",
                        howSure: .init(words: "fairly sure", level: 3),
                        restsOn: 6
                    ),
                ],
                quietLine: nil
            ),
            Flows.KnownArea(
                id: "family",
                title: "family",
                answers: [],
                quietLine: "i don't know much about your family yet. tell me about them whenever you like."
            ),
        ]
    )
}
#endif
