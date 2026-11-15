import Foundation
import Observation
@testable import Retrospect
import Testing

/// J.titles (change 8, F122): a journal's one-line title in the list on the left. The server's short title when
/// it has written one; until then the person's first words, cut at a whole word and never opening with filler.
/// The first-words cases are the brain's own (`tests/fixtures/gates/j-titles.json`, "fallback"), so the two
/// implementations are held to the same answers.
@MainActor
struct EntryTitleTests {
    typealias Entry = Flows.Journal.Entry

    @Observable
    final class Listed: EntriesData {
        let page: [Entry]
        var isOffline = false
        let today = "2026-10-21"
        let timeZone = TimeZone.gmt

        init(_ page: [Entry]) {
            self.page = page
        }

        func entries(cursor _: String?, query: String?) async -> Result<Flows.Page<Entry>, Flows.Failure> {
            let found = query.map { query in page.filter { $0.text.localizedCaseInsensitiveContains(query) } } ?? page
            return .success(Flows.Page(items: found, nextCursor: nil))
        }

        func entry(id _: String) async -> Result<Entry, Flows.Failure> {
            .failure(Flows.Failure(.notFound))
        }

        func retry(clientEntryId _: String) async {}

        func delete(id _: String) async -> Flows.Journal.WriteOutcome {
            Issue.record("the title fixture must never delete entries")
            return .failed(Flows.Failure(.notFound))
        }
    }

    private func titled() throws -> [Entry] {
        let object = try JSONSerialization.jsonObject(with: Fixtures.data("02", "entries.list.titled")) as? [String: Any]
        let data = try JSONSerialization.data(withJSONObject: #require(object?["data"]))
        return try Backend.Coding.decoder.decode(Backend.Endpoints.EntriesList.Listed.self, from: data).entries
    }

    /// The brain's "fallback" cases: the words, the width, and the cut.
    private static let cuts: [(text: String, limit: Int, expected: String)] = [
        ("Oh dude, I do need this product. I do not want to lose track of what I said.", 32, "I do need this product"),
        ("Dentist at 3 today, dreading it.", 32, "Dentist at 3 today, dreading it"),
        ("um so I have the investor call tomorrow at ten", 32, "I have the investor call"),
        ("Supercalifragilisticexpialidocious and so on and on", 12, "Supercalifra"),
        ("   Got my blood\n\ntest results back today.  ", 20, "Got my blood test"),
        ("ok", 32, "ok"),
        ("", 32, ""),
        ("We got the apartment!! Move in is the first of the month.", 24, "We got the apartment"),
        ("like I don't even know where to start", 32, "I don't even know where to start"),
        ("naïve café thoughts — über long sentence that keeps going", 18, "naïve café"),
    ]

    @Test("first words: cut at a whole word, at the first sentence when it fits, never opening with filler")
    func firstWords() {
        for cut in Self.cuts {
            let words = EntryWords.firstWords(cut.text, limit: cut.limit)
            #expect(words == cut.expected, "\(cut.text)")
            #expect(words.count <= cut.limit)
        }
    }

    @Test("first words never end inside a word, at any width, unless the first word alone is longer than the width")
    func neverMidWord() {
        let texts = [
            "I skipped the run again this morning. Third time this week.",
            "so basically the launch slipped again, we're now looking at the 12th",
            "Three things I'm grateful for: the light this morning, the coffee Sam made",
            "uh grocery list for the dinner on Saturday, salmon, lemons, that good bread",
        ]
        for text in texts {
            let whole = Set(text.split(separator: " ").map { $0.trimmingCharacters(in: .punctuationCharacters) })
            for limit in 8 ... 48 {
                let cut = EntryWords.firstWords(text, limit: limit)
                let last = cut.split(separator: " ").last.map { $0.trimmingCharacters(in: .punctuationCharacters) } ?? ""
                #expect(cut.count <= limit && !cut.isEmpty, "\(limit): \(cut)")
                #expect(whole.contains(last), "\(limit): '\(cut)' ends inside a word")
                #expect(!["uh", "so", "um", "oh"].contains(cut.split(separator: " ").first.map(String.init)?.lowercased() ?? ""))
            }
        }
    }

    @Test("the server's title wins when there is one; a missing or blank one falls back to the first words")
    func titleOrFirstWords() throws {
        let entries = try titled()
        #expect(entries.map(\.title) == ["The long way home", nil])
        #expect(entries.map { EntryWords.title(of: $0) } == ["The long way home", "dentist at 3 today, dreading it"])

        let local = Entry(
            local: "a", kind: .typed, text: "Oh dude, I do need this product. I do n",
            createdAt: Date(), day: "2026-10-21", delivery: .waiting
        )
        #expect(local.title == nil)
        #expect(EntryWords.title(of: local) == "I do need this product")
    }

    @Test("a kept copy of an entry keeps its title (the today cache and a search's re-made entry)")
    func titleSurvivesACopy() throws {
        let entry = try #require(try titled().first)
        let kept = try Backend.Coding.decoder.decode(Entry.self, from: Backend.Coding.encoder.encode(entry))
        #expect(kept.title == "The long way home")
        #expect(entry.replacingMatches([Entry.Match(start: 0, length: 2)]).title == "The long way home")
    }

    @Test("the drawer's rows are one-line titles; a search still shows the words its matches point into")
    func drawerRows() async throws {
        let entries = try titled()
        let drawer = DrawerModel(data: Listed(entries), debounce: .zero)
        await drawer.load()
        guard case let .list(sections) = drawer.state else {
            Issue.record("expected a list, got \(drawer.state)")
            return
        }
        #expect(sections.flatMap(\.rows).map(\.words) == ["The long way home", "dentist at 3 today, dreading it"])
        #expect(sections.flatMap(\.rows).allSatisfy { $0.words.count <= EntryWords.titleLimit })

        let search = DrawerModel(data: Listed(entries), query: "canal", debounce: .zero)
        await search.load()
        guard case let .list(found) = search.state else {
            Issue.record("expected matches, got \(search.state)")
            return
        }
        #expect(found.flatMap(\.rows).map(\.words) == ["um so I walked the long way home by the canal. felt lighter after."])
    }
}
