import Foundation
@testable import Retrospect
import Testing

extension YouWordsTests {
    private func unknown(_ type: (some Flows.ContractEnum).Type) throws {
        #expect(try JSONDecoder().decode(type, from: Data("\"future-value\"".utf8)) == .unknown)
    }

    @Test func everyClosedEnumHasAnUnknownFallback() throws {
        try unknown(Backend.You.NodeKind.self)
        try unknown(Backend.You.ClaimKind.self)
        try unknown(Backend.You.Sureness.self)
        try unknown(Backend.You.SourceKind.self)
        try unknown(Backend.You.Stance.self)
        try unknown(Backend.You.Slot.self)
        try unknown(Backend.You.AreaID.self)
        try unknown(Backend.You.Search.Outcome.self)
        try unknown(Backend.You.Search.Sure.self)
        try unknown(Backend.You.Search.Reason.self)
        try unknown(Backend.You.Verdict.Value.self)
        try unknown(Backend.You.SourceStatus.self)
        try unknown(Backend.You.SourceWhere.self)
        try unknown(Backend.You.NodeQuestion.Kind.self)
    }

    @Test func missingClaimAndUnknownAreaStayVisible() throws {
        let node = try Self.payload(Backend.Endpoints.NodeByID.Found.self, "node.person.nofact").node
        let value = Flows.YouWords.node(node, now: Date(timeIntervalSince1970: 1_792_584_000))
        #expect(value.belief == node.name)
        #expect(value.meta == "comes up 3 times")
        #expect(!value.canConfirm)
        let area = Backend.You.Understanding.Area(id: .unknown, silent: true, answers: [])
        let known = Flows.YouWords.understanding(.init(asOf: "2026-10-21", moved: .init(since: nil, answersChanged: 0), areas: [area]))
        #expect(known.areas.first?.title == "other")
        #expect(known.areas.first?.quietLine != nil)
        #expect(Flows.YouWords.day(nil) == nil)
        #expect(Flows.YouWords.day("bad-date") == nil)
    }

    @Test func listedSourcesOnlyUseDoorNamesAndStatuses() throws {
        let sources = try Self.payload(Backend.Endpoints.SourcesList.Found.self, "sources", folder: "06").sources
        let shown = Flows.YouWords.sources(sources)
        #expect(shown.map(\.name) == sources.filter { $0.status != .comingSoon }.map(\.name))
        #expect(shown.map(\.status) == sources.filter { $0.status != .comingSoon }.map(\.status))
    }
}

struct YouWordsTests {
    static func payload<T: Decodable>(_ type: T.Type, _ name: String, folder: String = "05") throws -> T {
        let envelope = try JSONDecoder.contract.decode(ContractFixtureTests.Envelope<T>.self, from: Fixtures.data(folder, name))
        return envelope.data
    }

    @Test func relativeDatesUseAFixedClock() {
        let today = Date(timeIntervalSince1970: 1_792_584_000) // 21 October 2026 UTC
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        #expect(Flows.YouWords.relative(today, now: today, calendar: calendar) == "today")
        #expect(Flows.YouWords.relative(today.addingTimeInterval(-86400), now: today, calendar: calendar) == "yesterday")
        #expect(Flows.YouWords.relative(today.addingTimeInterval(-86400 * 5), now: today, calendar: calendar) == "last week")
        #expect(Flows.YouWords.relative(today.addingTimeInterval(-86400 * 40), now: today, calendar: calendar) == "in september")
    }

    @Test func titlesAndQuietLines() throws {
        let wire = try Self.payload(Backend.Endpoints.Understanding.Found.self, "understanding.dayone").understanding
        let known = Flows.YouWords.understanding(wire)
        #expect(known.areas.map(\.title) == [
            "who you are",
            "what you want",
            "what you do",
            "where your attention goes",
            "the people around you",
            "how you work",
            "what gets in the way",
            "how you speak",
        ])
        #expect(known.areas.map(\.quietLine) == [
            "i'm still getting to know you. tell me about yourself whenever you like.",
            "i don't know much about what you want yet. there's room to work it out together.",
            "i'm still learning what your days hold. tell me about one whenever you like.",
            "i'm still learning what draws your attention. tell me what stayed with you.",
            "i don't know much about your people yet. tell me about them whenever you like.",
            "i'm still learning how you work. tell me what makes a day feel good.",
            "i don't know what gets in your way yet. you can talk it through here.",
            "i'm still getting to know your voice. say it in your own words.",
        ])
        #expect(Flows.YouWords.title(.unknown) == "other")
        #expect(!Flows.YouWords.quiet(.unknown).isEmpty)
    }

    @Test func unknownValuesAndEvidence() throws {
        #expect(try JSONDecoder().decode(Backend.You.NodeKind.self, from: Data("\"person\"".utf8)) == .unknown)
        #expect(try JSONDecoder().decode(Backend.You.Via.self, from: Data("\"future\"".utf8)) == .unknown)
        for via in Backend.You.Via.allCases {
            let evidence = Backend.You.Evidence(
                source: .init(kind: .entry, id: "fixture", label: nil),
                via: via,
                date: "2026-10-20",
                excerpt: "fixture words",
                stance: .unknown
            )
            let row = Flows.YouWords.evidence(evidence)
            #expect(row.kind == (via == .calendar ? .calendar : ([.journal, .voice, .conversation].contains(via) ? .yourWords : .record)))
            #expect(row.words == "fixture words")
            #expect(row.meta.hasPrefix("20 oct · "))
        }
        #expect(Flows.Evidence.Kind.record.symbol == "doc.text")
    }

    @Test func statesDescribeOnlyTheirName() {
        let state = Flows.YouState.content(Flows.SourceEntry(id: "private-id", words: "private words", meta: "private title", read: true, supports: []))
        #expect(String(describing: state) == "content")
        #expect(String(reflecting: state) == "content")
    }
}

extension YouWordsTests {
    @Test func abstainCopyAndSentenceRuns() throws {
        let lines: [(Flows.AbstainReason, String)] = [
            (.nothingFound, "answers about you appear here, drawn from what you share. try writing or talking about what's on your mind."),
            (.notAnswered, "the closest:"),
            (.couldNotWrite, "retro couldn't put that into words. try asking another way."),
            (.ownWordsOnly, "retro couldn't put that into words. try asking another way."),
            (.unknown, "retro couldn't put that into words. try asking another way."),
        ]
        for (reason, words) in lines {
            #expect(reason.words == words)
        }
        let wire = try YouWordsTests.payload(Backend.Endpoints.SearchYou.Found.self, "search.found.v1").search
        let answer = Flows.YouWords.search(wire)
        #expect(answer.kind == .found)
        #expect(answer.headline == [
            .init("you signed up for the half in march on 2 september.", source: 4),
            .init("since mid october, runs have stopped on days with late meetings.", sources: [1, 2]),
            .init("evening runs may be the ones you skip most.", source: 3),
        ])
        #expect(answer.secondLine == nil)
        #expect(!answer.secondLineIsGuess)
        let ownWords: [Backend.You.Via] = [.journal, .voice, .conversation]
        for (source, row) in zip(wire.sources, answer.sources) {
            #expect(row.id == source.n)
            #expect(row.words == source.snippet)
            let expectedOpen: Flows.SourceOpen = ownWords.contains(source.via)
                ? .entry(id: source.source.id) : .source(kind: source.source.kind.rawValue, id: source.source.id)
            #expect(row.open == expectedOpen)
        }
        for (name, reason) in [
            ("search.abstained.nothing", Flows.AbstainReason.nothingFound),
            ("search.abstained.closest", .ownWordsOnly),
            ("search.abstained.not-answered", .notAnswered),
        ] {
            let wire = try YouWordsTests.payload(Backend.Endpoints.SearchYou.Found.self, name).search
            let answer = Flows.YouWords.search(wire)
            #expect(answer.kind == .abstained)
            #expect(answer.abstainReason == reason)
            #expect(answer.sources.count == wire.sources.count)
        }
    }
}

extension YouWordsTests {
    @Test func searchUnknownsUncitedSentencesAndEverySourceVia() {
        let wire = Backend.You.Search(
            id: "fixture", query: "fixture question", outcome: .unknown,
            sentences: (0 ..< 6).map { _ in Backend.You.Search.Sentence(text: "sentence", cites: [], sure: .unknown) },
            guessCount: 0, abstain: nil,
            sources: Backend.You.Via.allCases.enumerated().map { index, via in
                .init(
                    n: index + 1,
                    source: .init(kind: .entry, id: "fixture", label: nil),
                    via: via,
                    date: "2026-10-20",
                    snippet: "fixture words",
                    matches: []
                )
            }
        )
        let answer = Flows.YouWords.search(wire)
        #expect(answer.kind == .abstained)
        #expect(answer.abstainReason == .unknown)
        #expect(answer.headline.count == 5)
        #expect(answer.headline.allSatisfy { $0.text == "sentence" && $0.sources.isEmpty })
        let ownWords: [Backend.You.Via] = [.journal, .voice, .conversation]
        for (via, row) in zip(Backend.You.Via.allCases, answer.sources) {
            #expect(row.meta == via.rawValue + " · 20 oct")
            #expect(!row.backsGuessOnly)
            let expectedOpen: Flows.SourceOpen = ownWords.contains(via)
                ? .entry(id: "fixture") : .source(kind: "entry", id: "fixture")
            #expect(row.open == expectedOpen)
        }
    }
}
