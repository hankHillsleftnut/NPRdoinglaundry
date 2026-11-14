import Foundation
@testable import Retrospect
import Testing

/// JR.live.brief: the served brief (contract 02 §3) becomes JR-2's words.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct BriefSheetContentTests {
    typealias Journal = Flows.Journal

    private func latest(_ fixture: String) throws -> Journal.Brief {
        struct Envelope: Decodable { let data: Backend.Endpoints.BriefLatest.Latest }
        let decoded = try Backend.Coding.decoder.decode(Envelope.self, from: Fixtures.data("02", fixture)).data
        return try #require(decoded.brief)
    }

    private func brief(kind: Journal.Brief.Kind = .brief, parts: [Journal.Brief.Part]) -> Journal.Brief {
        Journal.Brief(id: "b", date: "2026-10-21", kind: kind, parts: parts, audio: nil, createdAt: Date(timeIntervalSince1970: 0))
    }

    private func part(_ text: String, why: String? = nil, sources: [Journal.SourceRef] = []) -> Journal.Brief.Part {
        Journal.Brief.Part(text: text, why: why, sources: sources, startSeconds: nil)
    }

    @Test("the served brief: two parts, each titled by its first sentence, with no why and no source")
    func servedBrief() throws {
        let served = try latest("brief.latest.v2")

        let content = BriefSheetContent(brief: served)

        guard case let .brief(parts) = content.kind else {
            Issue.record("expected a brief, got \(content.kind)")
            return
        }
        #expect(parts.count == 2)
        #expect(parts.map(\.title) == [
            "a quieter start than usual",
            "the walk by the canal keeps coming up on the days you say you felt lighter",
        ])
        #expect(parts.allSatisfy { $0.why == nil && $0.source == nil }, "the served sources carry no label")
    }

    @Test("F68: each part carries all of its words, so the card can be read along; the title stays the first sentence")
    func partsCarryTheirWords() {
        let content = BriefSheetContent(brief: brief(parts: [part("Morning. Three things today. The call is at 10.")]))
        guard case let .brief(parts) = content.kind else {
            Issue.record("expected a brief")
            return
        }
        #expect(parts[0].title == "Morning")
        #expect(parts[0].text == "Morning. Three things today. The call is at 10.")
    }

    @Test("a title is the first sentence: up to '. ', '? ' or '! ', else the whole text, trimmed")
    func titles() {
        #expect(BriefSheetContent.title(of: "slept short. the call is at 10.") == "slept short")
        #expect(BriefSheetContent.title(of: "did you sleep? the call is at 10") == "did you sleep?")
        #expect(BriefSheetContent.title(of: "go! now") == "go!")
        #expect(BriefSheetContent.title(of: "  one line with no stop  ") == "one line with no stop")
        #expect(BriefSheetContent.title(of: "only one sentence.") == "only one sentence")
        #expect(BriefSheetContent.title(of: "version 2.5 is out") == "version 2.5 is out", "a full stop with no space after it is not an end")
    }

    @Test("a part's why is carried; its source is the labels joined, empty ones dropped, nil when none")
    func whyAndSource() {
        let labelled = part("a. b", why: "here for your goal: raise the seed", sources: [
            .init(kind: .entry, id: "1", label: "the link you sent"),
            .init(kind: .fact, id: "2", label: nil),
            .init(kind: .pattern, id: "3", label: ""),
            .init(kind: .saved, id: "4", label: "tuesday"),
        ])
        let one = part("c", sources: [.init(kind: .entry, id: "1", label: "the link you sent"), .init(kind: .fact, id: "2", label: nil)])
        let bare = part("d", sources: [.init(kind: .entry, id: "1", label: nil)])

        let content = BriefSheetContent(brief: brief(parts: [labelled, one, bare]))

        guard case let .brief(parts) = content.kind else {
            Issue.record("expected a brief")
            return
        }
        #expect(parts[0].why == "here for your goal: raise the seed")
        #expect(parts[0].source == "the link you sent · tuesday")
        #expect(parts[1].source == "the link you sent")
        #expect(parts[2].source == nil)
    }

    @Test("a quiet brief is one line and a note; an unknown kind reads as a brief")
    func quietAndUnknown() throws {
        let quiet = try BriefSheetContent(brief: latest("brief.latest.quiet"))
        #expect(quiet.kind == .quiet(line: "nothing new since your last brief. i'll keep listening.", note: "a quiet day"))

        let empty = BriefSheetContent(brief: brief(kind: .quiet, parts: []))
        #expect(empty.kind == .quiet(line: "", note: "a quiet day"))

        let unknown = BriefSheetContent(brief: brief(kind: .unknown, parts: [part("one. two")]))
        guard case let .brief(parts) = unknown.kind else {
            Issue.record("expected a brief")
            return
        }
        #expect(parts.map(\.title) == ["one"])
    }
}
