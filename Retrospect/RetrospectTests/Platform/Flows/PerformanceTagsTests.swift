import Foundation
@testable import Retrospect
import Testing

/// F62: bracketed performance tags are directions for the voice, never words on screen.
struct PerformanceTagsTests {
    @Test("tags come out and the words close up", arguments: [
        ("[excited] Good morning.", "Good morning."),
        ("So [pause] here we are.", "So here we are."),
        ("Well [sighs]. Next.", "Well. Next."),
        ("Then it rained [laughs softly]", "Then it rained"),
        ("[whispering] a [short pause] b", "a b"),
        ("[excited][pause]Hi", "Hi"),
        ("[sighs]", ""),
    ])
    func stripped(raw: String, shown: String) {
        #expect(raw.withoutPerformanceTags == shown)
    }

    @Test("brackets that are not directions stay", arguments: [
        "plain words",
        "see [1] for more",
        "a [link](https://example.com) here",
        "price [$5] today",
        "",
    ])
    func kept(text: String) {
        #expect(text.withoutPerformanceTags == text)
    }

    @Test("a brief's words are stripped on the way in, and the share text carries none")
    func briefAndShare() throws {
        let part = Flows.Journal.Brief.Part(text: "[warmly] Morning. Three things.", why: nil, sources: [], startSeconds: nil)
        #expect(part.text == "Morning. Three things.")
        let json = Data(#"{"text":"[excited] Hi [pause] there","sources":[]}"#.utf8)
        #expect(try JSONDecoder().decode(Flows.Journal.Brief.Part.self, from: json).text == "Hi there")
        let item = Flows.PlaybackItem(id: "b", kind: .brief, title: "[calm] today's brief", parts: [], durationSeconds: nil)
        #expect(item.title == "today's brief")
        let line = Flows.TranscriptLine(id: 0, text: "[excited] Go.", startSeconds: nil)
        #expect(line.text == "Go.")
    }

    @Test("the library's hero and squares read the episode's title and chapter line without tags")
    func librarySummary() throws {
        let json = Data(#"""
        {"id":"e1","kind":"weekly","number":2,"title":"[warm] A steadier week","about":"[excited] Work · Sleep [pause] well",
         "durationSeconds":600,"timing":"measured","createdAt":"2026-11-03T08:00:00.000Z","hasAudio":true}
        """#.utf8)
        let summary = try Backend.Coding.decoder.decode(Backend.Podcasts.EpisodeSummary.self, from: json)
        #expect(summary.title == "A steadier week")
        #expect(summary.about == "Work · Sleep well")
        #expect(summary.number == 2)
        #expect(summary.coversFrom == nil)
    }
}
