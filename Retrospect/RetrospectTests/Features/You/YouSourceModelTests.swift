@testable import Retrospect
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct YouSourceModelTests {
    @Test func offlineAndFailedStayDistinctAndSourceKindSurvivesTheRoute() async {
        let offline = YouSourceModel(sourceID: SampleYou.sleepEntry.id, data: SampleYou(scenario: .offline))
        await offline.load()
        #expect(offline.state == .offline(nil))
        let failed = YouSourceModel(sourceID: "saved:fixture-id", data: SampleYou(scenario: .failed))
        #expect(failed.sourceKind == "saved")
        #expect(failed.sourceID == "fixture-id")
        #expect(String(describing: failed.state) == "loading")
        let server = YouSourceModel(sourceID: SampleYou.sleepEntry.id, data: SampleYou(scenario: .failed))
        await server.load()
        #expect(server.state == .failed(.server))
    }

    @Test("loads Paper's entry once; an unknown id is gone")
    func loads() async {
        let model = YouSourceModel(sourceID: SampleYou.sleepEntry.id, data: SampleYou())
        await model.load()
        #expect(model.entry == SampleYou.sleepEntry)
        await model.load()
        #expect(model.entry == SampleYou.sleepEntry)
        let missing = YouSourceModel(sourceID: "nope", data: SampleYou())
        await missing.load()
        #expect(missing.state == .failed(.gone))
    }

    @Test("a document's text is read into blocks before it shows; your own words are drawn as written")
    func blocks() async {
        let document = YouSourceModel(sourceID: SampleYou.moveNotes.id, data: SampleYou())
        #expect(document.blocks.isEmpty)
        await document.load()
        #expect(document.entry == SampleYou.moveNotes)
        // the text opens with its own name as a heading: the page draws the name once
        #expect(document.blocks == Array(SourceText.blocks(SampleYou.moveNotesText).dropFirst()))
        #expect(SourceText.blocks("# Other\ntext", under: "Notes") == [.heading(level: 1, text: "Other"), .paragraph("text")])
        let words = YouSourceModel(sourceID: SampleYou.sleepEntry.id, data: SampleYou())
        await words.load()
        #expect(words.blocks.isEmpty)
    }

    @Test("this supports: an answer opens YO-5; a goal (another group) has nothing behind it yet")
    func opener() {
        let entry = SampleYou.sleepEntry
        let navigator = YouNavigator()
        navigator.opener(for: entry.supports[0])?()
        #expect(navigator.path == [.whatIKnow])
        #expect(navigator.opener(for: entry.supports[1]) == nil)
        navigator.pop()
        #expect(navigator.path.isEmpty)
    }

    @Test("YO-3 is registered with its drawn state")
    func registered() {
        #expect(ScreenRegistry.screen("YO-3")?.states == ["rest", "document", "markdown", "long"])
    }
}
