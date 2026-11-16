import Foundation
@testable import Retrospect
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PlayerSheetModelTests {
    private let clock = TestClock()

    @Test("the reading label follows chapter boundaries and seeks backwards")
    func readingChapter() {
        let playback = SamplePlayback(scenario: .weeklyEpisodeStill, clock: clock)
        let sheet = PlayerSheetModel(playback: playback, transcript: SampleEpisodeTranscript.weekly, onCollapse: {})
        for part in SamplePlayback.weeklyEpisode.parts.reversed() {
            playback.seek(to: part.startSeconds)
            #expect(sheet.readingTitle == part.title)
        }
    }

    @Test("no chapters, untitled or blank chapters and a newly loaded item draw no label: the header already shows the title")
    func readingTitleFallback() async {
        let sheet = model(.teasePaused)
        #expect(sheet.readingTitle == nil)
        let item = Flows.PlaybackItem(id: "no-chapters", kind: .episode, title: "Episode title", parts: [], durationSeconds: 60)
        await sheet.playback.load(item)
        #expect(sheet.readingTitle == nil)
        let blank = Flows.PlaybackItem(
            id: "blank", kind: .episode, title: "Episode title",
            parts: [.init(id: 0, title: "   ", text: "words", startSeconds: 0)], durationSeconds: 60
        )
        await sheet.playback.load(blank)
        #expect(sheet.readingTitle == nil)
    }

    @Test("the label is found by the part's id, not its position")
    func readingTitleById() async {
        let sheet = model(.teasePaused)
        let item = Flows.PlaybackItem(
            id: "ids", kind: .episode, title: "Episode title",
            parts: [
                .init(id: 1, title: "first", text: "a", startSeconds: 0),
                .init(id: 5, title: "second", text: "b", startSeconds: 30),
            ],
            durationSeconds: 60
        )
        await sheet.playback.load(item)
        sheet.playback.seek(to: 10)
        #expect(sheet.readingTitle == "first")
        sheet.playback.seek(to: 40)
        #expect(sheet.readingTitle == "second")
    }

    private func model(_ scenario: Flows.PlaybackScenario, onCollapse: @escaping () -> Void = {}) -> PlayerSheetModel {
        PlayerSheetModel(
            playback: SamplePlayback(scenario: scenario, clock: clock),
            transcript: SampleTranscript.tease,
            onCollapse: onCollapse
        )
    }

    @Test("the sheet's state follows the player's, every case", arguments: [
        (Flows.PlaybackState.idle, PlayerSheetModel.State.waiting),
        (.buffering, .waiting),
        (.playing, .playing),
        (.paused, .paused),
        (.ended, .ended),
        (.failed(Flows.Failure(.network)), .failed),
        (.offline, .offline),
    ])
    func stateFromPlayer(playback: Flows.PlaybackState, sheet: PlayerSheetModel.State) {
        #expect(PlayerSheetModel.State(playback) == sheet)
    }

    @Test("as drawn: playing on the line Paper lights (the third, at 0:04) with Paper's title")
    func asDrawn() {
        let sheet = model(.teaseStill)
        #expect(sheet.state == .playing)
        #expect(sheet.playback.position == 4)
        #expect(sheet.currentLine == 2)
        #expect(sheet.title == "the week you started")
    }

    @Test("the lit line follows the player: a seek to 0:02 lights the second line, back 15 the first; the end lights the last")
    func litLineFollowsThePlayer() {
        let sheet = model(.teasePaused)
        sheet.playback.seek(to: 2)
        #expect(sheet.currentLine == 1)
        sheet.playback.seek(to: 1.999)
        #expect(sheet.currentLine == 0)
        sheet.playback.skip(by: -15)
        #expect(sheet.playback.position == 0)
        #expect(sheet.currentLine == 0)
        #expect(model(.teaseEnded).currentLine == 4)
        #expect(model(.teaseEnded).state == .ended)
    }

    @Test("the tease starts at 0:00, playing")
    func teaseStartsAtTheStart() {
        let sheet = model(.tease)
        #expect(sheet.playback.position == 0)
        #expect(sheet.state == .playing)
        #expect(sheet.currentLine == 0)
    }

    @Test("when the player moves on to another item, nothing is lit and the header follows the new item")
    func anotherItemLightsNothing() async {
        let sheet = model(.teasePaused)
        #expect(sheet.currentLine == 2)
        await sheet.playback.load(SamplePlayback.item(for: .briefPaused))
        #expect(sheet.currentLine == nil, "never this episode's line against another item's time")
        #expect(sheet.title == "today's brief", "the header reads the player's item, live")
    }

    @Test("collapse is handed over once, however often it's tapped")
    func collapseOnce() {
        var collapses = 0
        let sheet = model(.teaseStill) { collapses += 1 }
        sheet.collapse()
        sheet.collapse()
        #expect(collapses == 1)
        #expect(sheet.hasCollapsed)
    }

    @Test("the tease is 10 seconds in one part (founder Q5 = B): one capsule, \"00:00 / −00:10\", no chapter name")
    func teaseIsTenSeconds() {
        let item = SamplePlayback.tease
        #expect(item.kind == .episode)
        #expect(item.durationSeconds == 10)
        #expect(item.parts.count == 1)
        #expect(item.parts[0].title == nil)
        let math = ScrubberMath(width: 346, duration: 10, partStarts: item.parts.map(\.startSeconds))
        #expect(math.segments.count == 1)
        #expect(math.segments[0].width == 346)
        #expect(ScrubberWords.clock(0) == "00:00")
        #expect(ScrubberWords.remaining(10) == "\u{2212}00:10")
        #expect(ScrubberWords.partName(0, of: 1, title: item.parts[0].title, style: .title) == "")
        // every line starts inside the episode, so each is lit in its turn
        #expect(SampleTranscript.tease.lines.allSatisfy { ($0.startSeconds ?? -1) >= 0 && ($0.startSeconds ?? 99) < 10 })
    }

    @Test("the \"…\" menu is the build note's: chapters (opens more) then download, both not available yet (founder Q2 = B)")
    func moreMenu() {
        #expect(PlayerSheetModel.MoreItem.allCases.map(\.title) == ["chapters", "download"])
        #expect(PlayerSheetModel.MoreItem.chapters.opensMore)
        #expect(!PlayerSheetModel.MoreItem.download.opensMore)
        #expect(PlayerSheetModel.notAvailableYet == "not available yet")
    }

    @Test("share hands over the line of text the founder chose (Q3 = B), from the player's item")
    func shareText() async {
        let sheet = model(.teaseStill)
        #expect(sheet.shareText == "the week you started · retrospect")
        await sheet.playback.load(SamplePlayback.item(for: .briefPaused))
        #expect(sheet.shareText == "today's brief · retrospect")
    }

    @Test("the tease is on the phone: its downloaded stretch is the whole capsule (founder Q4 = B)")
    func teaseIsFullyDownloaded() {
        #expect(model(.teaseStill).playback.buffered == 1)
    }

    @Test("\"correct this part\" reads Paper's words (26OW-0)")
    func correctThisPartWords() {
        #expect(CorrectThisPart.words == "correct this part")
    }

    @Test("the launcher opens every player state")
    func launcherStates() {
        #expect(ScreenRegistry.screen("player")?.states == ["tease", "tease-still", "tease-paused", "tease-ended", "lyrics"])
        #expect(ScreenRegistry.allIDs.filter { $0 == "player" }.count == 1)
    }

    // MARK: PC.feedback

    @Test(
        "without a feedback closure the verdicts do nothing and the menu is chapters and download; with one, a tap is a call, and a change of mind calls again"
    )
    func giving() {
        let plain = model(.teasePaused)
        plain.give(.more)
        #expect(plain.givenVerdict == nil)
        #expect(plain.menuItems == [.more(.chapters), .more(.download)])

        var given: [Backend.Podcasts.FeedbackVerdict] = []
        let sheet = PlayerSheetModel(
            playback: SamplePlayback(scenario: .teasePaused, clock: clock), transcript: SampleTranscript.tease, onCollapse: {},
            feedback: { given.append($0) }
        )
        sheet.give(.more)
        #expect(given == [.more])
        #expect(sheet.givenVerdict == .more)
        sheet.give(.less)
        #expect(given == [.more, .less])
        #expect(sheet.givenVerdict == .less)
    }

    @Test("repeated verdict taps send once per choice, including a return to the first verdict")
    func repeatedVerdictsAreIgnored() {
        var given: [Backend.Podcasts.FeedbackVerdict] = []
        let sheet = PlayerSheetModel(
            playback: SamplePlayback(scenario: .teasePaused, clock: clock), transcript: SampleTranscript.tease, onCollapse: {},
            feedback: { given.append($0) }
        )
        for verdict in [Backend.Podcasts.FeedbackVerdict.more, .more, .more, .less, .less, .more] {
            sheet.give(verdict)
        }
        #expect(given == [.more, .less, .more])
        #expect(sheet.givenVerdict == .more)
    }

    @Test("the \"…\" menu has two rows without feedback and four with it, the verdicts first")
    func menuRows() {
        let sheet = PlayerSheetModel(
            playback: SamplePlayback(scenario: .teasePaused, clock: clock), transcript: SampleTranscript.tease, onCollapse: {},
            feedback: { _ in }
        )
        #expect(model(.teasePaused).menuItems.count == 2)
        #expect(sheet.menuItems.count == 4)
        #expect(sheet.menuItems.prefix(2) == [.feedback(.moreLikeThis), .feedback(.lessLikeThis)])
        #expect(PlayerSheetModel.FeedbackItem.allCases.map(\.title) == ["more like this", "less like this"])
        #expect(PlayerSheetModel.FeedbackItem.allCases.map(\.verdict) == [.more, .less])
    }
}
