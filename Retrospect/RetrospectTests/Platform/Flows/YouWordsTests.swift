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
        // Y.live-steps: numbered as the answer cites them (the brain's 4, 1, 2, 3 read 1, 2, 3, 4), used rows first
        #expect(answer.headline == [
            .init("you signed up for the half in march on 2 september.", source: 1),
            .init("since mid october, runs have stopped on days with late meetings.", sources: [2, 3]),
            .init("evening runs may be the ones you skip most.", source: 4),
        ])
        #expect(answer.secondLine == nil)
        #expect(!answer.secondLineIsGuess)
        let ownWords: [Backend.You.Via] = [.journal, .voice, .conversation]
        #expect(answer.sources.map(\.number) == [1, 2, 3, 4])
        for (source, row) in zip([4, 1, 2, 3].compactMap { n in wire.sources.first { $0.n == n } }, answer.sources) {
            #expect(row.id == source.source.kind.rawValue + ":" + source.source.id)
            // Y.source-names: the door's title; your own words in quotes; "kind · month year"
            #expect(row.title == (ownWords.contains(source.via) ? "\"\(source.snippet)\"" : source.snippet))
            #expect(row.meta == "\(source.kindLabel ?? "") · \(source.date == "2026-09-02" ? "sep" : "oct") 2026")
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
    @Test func sourceKindsChooseSupportedDestinationsBeforeVia() {
        for via in Backend.You.Via.allCases {
            #expect(Flows.YouWords.open(.init(kind: .fact, id: "fact-id", label: nil), via: via) == .node(.init(kind: "fact", id: "fact-id")))
            #expect(Flows.YouWords.open(.init(kind: .answer, id: "answer-id", label: nil), via: via) == .node(.init(kind: "answer", id: "answer-id")))
            #expect(Flows.YouWords.open(.init(kind: .unknown, id: "unknown-id", label: nil), via: via) == nil)
            #expect(Flows.YouWords.open(.init(kind: .pattern, id: "pattern-id", label: nil), via: via) == nil)
            #expect(Flows.YouWords.open(.init(kind: .turn, id: "turn-id", label: nil), via: via) == nil)
            #expect(Flows.YouWords.open(.init(kind: .saved, id: "saved-id", label: nil), via: via) == .source(kind: "saved", id: "saved-id"))
        }
        #expect(Flows.YouWords.open(.init(kind: .entry, id: "entry-id", label: nil), via: .journal) == .entry(id: "entry-id"))
        #expect(Flows.YouWords.open(.init(kind: .entry, id: "entry-id", label: nil), via: .document) == .source(kind: "entry", id: "entry-id"))
    }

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
            // an older server sends no title or kind word: the app names the kind from `via`, never "unknown"
            #expect(row.meta == Flows.YouWords.kind(nil, via: via) + " · oct 2026")
            #expect(!row.meta.contains("unknown"))
            #expect(row.title == (ownWords.contains(via) ? "\"fixture words\"" : "fixture words"))
            #expect(!row.backsGuessOnly)
            let expectedOpen: Flows.SourceOpen = ownWords.contains(via)
                ? .entry(id: "fixture") : .source(kind: "entry", id: "fixture")
            #expect(row.open == expectedOpen)
        }
    }
}

/// Change 22 (F102): a source shows a real name, a kind and a date; never "#" and never "unknown".
extension YouWordsTests {
    private func row(title: String?, kindLabel: String?, via: Backend.You.Via, snippet: String, date: String? = "2024-03-02") -> Flows.SourceResult {
        var source = Backend.You.Search.Source(
            n: 1,
            source: .init(kind: .entry, id: "fixture", label: nil),
            via: via,
            date: date,
            snippet: snippet,
            matches: []
        )
        source.title = title
        source.kindLabel = kindLabel
        let wire = Backend.You.Search(id: "fixture", query: "q", outcome: .found, sentences: [], guessCount: 0, abstain: nil, sources: [source])
        return Flows.YouWords.search(wire).sources[0]
    }

    @Test func sourceNames() {
        let doc = row(title: "Tenancy agreement, 22 Linden Street", kindLabel: "doc", via: .document, snippet: "# Untitled document")
        #expect(doc.title == "Tenancy agreement, 22 Linden Street")
        #expect(doc.meta == "doc · mar 2024")
        // the reported row, from a server that sends neither field: "unknown · # Untitled document…"
        let old = row(title: nil, kindLabel: nil, via: .unknown, snippet: "# Untitled document\n\n## Notes from the call\nmore")
        #expect(old.title == "Notes from the call")
        #expect(old.meta == "item · mar 2024")
        let note = row(title: "three weeks in", kindLabel: "your note", via: .journal, snippet: "three weeks in")
        #expect(note.title == "\"three weeks in\"")
        let empty = row(title: "", kindLabel: "unknown", via: .voice, snippet: " \n#\n", date: nil)
        #expect(empty.title == "voice note")
        #expect(empty.meta == "voice note")
        #expect(YouSourceRow.spoken(doc) == "Tenancy agreement, 22 Linden Street, doc, mar 2024")
        #expect(YouSourceRow.spoken(.init(id: "x", number: 3, title: "Packing list", meta: "doc · mar 2024")) == "source 3, Packing list, doc, mar 2024")
    }

    @Test func sourcePageNames() {
        let source = Backend.You.Source(
            source: .init(kind: .entry, id: "fixture", label: nil), via: .document, date: "2023-12-05",
            title: "Packing list", body: "- kettle", url: nil, yourReason: nil, kindLabel: "doc"
        )
        let entry = Flows.YouWords.source(source)
        #expect(entry.title == "Packing list")
        #expect(entry.meta == "doc · dec 2023")
        #expect(entry.words == "- kettle")
        // an older server's title is the via word: the name falls back to the first line
        let older = Backend.You.Source(
            source: source.source,
            via: .calendar,
            date: nil,
            title: "calendar",
            body: "board prep until 8",
            url: nil,
            yourReason: nil
        )
        let record = Flows.YouWords.source(older)
        #expect(record.title == "board prep until 8")
        #expect(record.words.isEmpty)
        #expect(record.meta == "calendar")
    }
}
