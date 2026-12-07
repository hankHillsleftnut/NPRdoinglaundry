#if DEBUG
import Foundation
@testable import Retrospect
import Testing

/// 76 A / N24 (7 Dec, "76 A ... 76-words B; 76-label A; 76-posts A; 76-research B; 76-cap B; 76-place A"): the session
/// page as the container, behind `-DemoContainer`, and journal A / N24 ("journal A"): Retro writes on a new journal's
/// page only on the first turn, behind `-DemoJournalWrite`. Today's behaviour is the default for both.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct V4ContainerTests {
    private static func source(_ name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Retrospect/Sandbox/VoiceDemo")
        return try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
    }

    private static func cards(_ session: V4Session) -> [V4Card] {
        session.chapters.flatMap { chapter in
            chapter.blocks.indices.flatMap { offset -> [V4Card] in
                var all: [V4Card] = []
                if case let .figure(media, caption) = chapter.blocks[offset] { all.append(V4Card(figure: media, caption: caption)) }
                return all + V4Container.cards(after: offset, in: chapter)
            }
        }
    }

    private static func turn(_ id: String, retro: Bool, _ text: String, show: V4Show? = nil) -> V4Run.Turn {
        V4Run.Turn(id: id, isRetro: retro, paragraphs: [text], show: show, began: Date())
    }

    // MARK: The switches

    @Test func theContainerFlagDefaultsToTodayAndReadsA() {
        #expect(V4Container.current == .today)
        #expect(V4Container.flag == "-DemoContainer")
        #expect(V4Container.allCases.map(\.rawValue) == ["today", "A"])
        #expect(V4Container.read([]) == .today)
        #expect(V4Container.read(["-DemoContainer"]) == .today)
        #expect(V4Container.read(["-DemoContainer", "B"]) == .today)
        #expect(V4Container.read(["-DemoContainer", "today"]) == .today)
        #expect(V4Container.read(["-DemoContainer", "A"]) == .cards)
        #expect(V4Container.read(["-DemoContainer", "a"]) == .cards)
    }

    @Test func theJournalWriteFlagDefaultsToTodayAndReadsA() {
        #expect(V4JournalWrite.current == .today)
        #expect(V4JournalWrite.flag == "-DemoJournalWrite")
        #expect(V4JournalWrite.read([]) == .today)
        #expect(V4JournalWrite.read(["-DemoJournalWrite", "nope"]) == .today)
        #expect(V4JournalWrite.read(["-DemoJournalWrite", "A"]) == .firstTurn)
    }

    // MARK: 76 A, the cards

    /// "smaller mornings" and one earlier session carry sample cards, and the ready session has every kind.
    @Test func theReadySessionCarriesEveryKindOfCard() {
        let ready = Self.cards(V4.ready)
        #expect(Set(ready.map(\.kind)) == Set(V4Card.Kind.allCases))
        let walk = Self.cards(V4.earlier[0])
        #expect(Set(walk.map(\.kind)).isSuperset(of: [.pattern, .clip, .post, .source, .episode, .photo]))
    }

    /// N24 "76-place A": a card is filed under the paragraph it supports, never under a figure or past the end.
    @Test func everyCardSitsAfterAParagraph() {
        for session in [V4.ready] + V4.earlier {
            for chapter in session.chapters {
                for offset in chapter.cards.keys {
                    #expect(chapter.blocks.indices.contains(offset), "\(session.id) \(chapter.heading)")
                    if chapter.blocks.indices.contains(offset), case .figure = chapter.blocks[offset] {
                        Issue.record("\(session.id) \(chapter.heading): cards filed under a figure")
                    }
                }
            }
        }
    }

    /// N24 "76-posts A": his own posts and ones he saved from others, each with its handle.
    @Test func postsAreHisOwnOrSavedAndShowTheHandle() {
        let posts = (Self.cards(V4.ready) + Self.cards(V4.earlier[0])).filter { $0.kind == .post }
        #expect(Set(posts.compactMap(\.origin)) == [.own, .saved])
        for post in posts {
            #expect(post.handle?.hasPrefix("@") == true)
            #expect(post.label.hasPrefix(post.origin == .own ? "your post" : "saved post"))
            #expect(post.spoken.contains(post.handle ?? "no handle"))
        }
    }

    /// N24 "76-research B": a source may come from the web; every source names its site and says web or saved.
    @Test func sourcesNameTheirSiteAndSayWebOrSaved() {
        let sources = (Self.cards(V4.ready) + Self.cards(V4.earlier[0])).filter { $0.kind == .source }
        #expect(Set(sources.compactMap(\.origin)) == [.web, .saved])
        for source in sources {
            #expect(source.site?.isEmpty == false)
            #expect(source.label == (source.origin == .web ? "source · from the web" : "source · saved"))
            #expect(source.spoken.contains(source.site ?? "no site"))
        }
    }

    /// N24 "76-words B": his own words are never a card in the writing, sample or live.
    @Test func hisOwnWordsAreNeverACard() {
        #expect(V4Card(show: V4Show(kind: .ownWords, label: "your words", why: "one thing before the phone")) == nil)
        for card in Self.cards(V4.ready) + Self.cards(V4.earlier[0]) where card.kind == .quote {
            #expect(card.origin == .saved)
            #expect(!card.label.contains("your words"))
        }
        let live = [Self.turn("a", retro: false, "the walk, I think"), Self.turn("b", retro: true, "Then the walk comes first.")]
        #expect(V4Container.written(live).map(\.id) == ["b"])
    }

    /// What Retro shows while he talks is the same card (and N24 "76-cap B": nothing caps how many).
    @Test func whatRetroShowsLiveIsACardOfTheSameFamily() {
        #expect(V4.shows.compactMap(V4Card.init(show:)).map(\.kind) == [.photo, .clip, .episode])
        let page = try? Self.source("V4SessionPage.swift")
        #expect(page?.contains("V4LiveWriting(") == true)
        // every reply's card is drawn: the written piece takes all of Retro's turns, with no limit on shown ones
        let turns = (0 ..< 5).map { Self.turn("r\($0)", retro: true, "Here it is.", show: V4.shows[$0 % V4.shows.count]) }
        #expect(V4Container.written(turns).compactMap { $0.show.flatMap(V4Card.init(show:)) }.count == 5)
    }

    /// VoiceOver: a card is one element and says its kind first.
    @Test func aCardSaysItsKindFirst() throws {
        for card in Self.cards(V4.ready) {
            #expect(card.spoken.hasPrefix(card.label))
            #expect(card.label.contains(card.kind == .photo ? "photo" : card.kind.rawValue))
        }
        let container = try Self.source("V4Container.swift")
        #expect(container.contains(".accessibilityElement(children: .ignore)\n        .accessibilityLabel(card.spoken)"))
    }

    // MARK: 76 A, the fold

    /// N24 "76-label A": "how this was made · N turns", N the real number of turns.
    @Test func theFoldCountsTheRealTurns() throws {
        #expect(V4Container.foldLabel(4) == "how this was made · 4 turns")
        #expect(V4Container.foldLabel(1) == "how this was made · 1 turn")
        let walk = V4.earlier[0]
        #expect(V4Container.turns(past: walk.conversation, live: []) == 4)
        let live = [Self.turn("a", retro: false, "ok. same again tomorrow."), Self.turn("b", retro: true, "")]
        #expect(V4Container.turns(past: walk.conversation, live: live) == 5)
        let container = try Self.source("V4Container.swift")
        #expect(container.contains(".accessibilityValue(open ? \"expanded\" : \"collapsed\")"))
        #expect(container.contains(".accessibilityLabel(V4Container.foldLabel(turns))"))
    }

    /// Today's page is untouched by default: the article keeps its figures and markers, the thread is not folded.
    @Test func todayStaysTheDefaultPage() throws {
        let page = try Self.source("V4SessionPage.swift")
        #expect(page.contains("var container = V4Container.today"))
        #expect(page.contains("thread(folded: false)"))
        #expect(!V4.ready.articleText.contains("source ·"))
    }

    // MARK: Journal A

    /// Journal A / N24: only Retro's first reply is written onto a new journal's page; today every reply is.
    @Test func retroWritesOnThePageOnlyOnTheFirstTurn() throws {
        #expect(V4JournalWrite.today.onPage(reply: 0))
        #expect(V4JournalWrite.today.onPage(reply: 3))
        #expect(V4JournalWrite.firstTurn.onPage(reply: 0))
        #expect(!V4JournalWrite.firstTurn.onPage(reply: 1))
        // today a reply inks only when it was typed back; A's one page reply always inks
        #expect(V4JournalWrite.today.inks(reply: 0, written: false) == false)
        #expect(V4JournalWrite.today.inks(reply: 2, written: true))
        #expect(V4JournalWrite.firstTurn.inks(reply: 0, written: false))
        let page = try Self.source("V4SessionPage.swift")
        #expect(page.contains("journalWrite.onPage(reply:"))
        #expect(page.contains(".modifier(V4ThreadLands())"))
    }

    /// A written answer is still being written until its last burst, and stop writes it out whole.
    @Test func aWrittenAnswerIsOwedUntilItIsWhole() {
        let run = V4Run(session: nil)
        run.send("fixed the bike chain")
        #expect(run.isWriting("written-0"))
        run.stop()
        #expect(!run.isWriting("written-0"))
    }

    /// N27: every card says why it is here. Posts and quotes carry a reason under the thing itself; the rest say
    /// where and when in their words; the top picture says where it is from.
    @Test func everyCardSaysWhyItIsHere() {
        let sessions = [V4.ready] + V4.earlier.prefix(1)
        for session in sessions {
            #expect(session.lead?.place != nil)
            for chapter in session.chapters {
                for card in chapter.cards.values.flatMap({ $0 }) {
                    if card.kind == .post || card.kind == .quote {
                        #expect(card.why != nil, "\(card.label) has no reason")
                    } else {
                        #expect(card.line.split(separator: " ").count >= 8, "\(card.label) says too little")
                    }
                }
            }
        }
    }

    /// N25: one radius in the session, the top image's; what sits inside a card is concentric with it.
    @Test func cornersAreConcentricWithTheTopImage() {
        #expect(V4Corner.surface == V4Look.tileRadius)
        #expect(V4Corner.surface == RDimension.radiusCard) // the app's card radius: one number, two names
        #expect(V4Corner.concentric(20, inset: 6) == 14)
        #expect(V4Corner.concentric(20, inset: 16) == V4Corner.floor)
        #expect(V4Corner.concentric(20, inset: 40) == V4Corner.floor)
        // N26: a small tile far from the corner takes a quarter of its side (R3), not the floor
        #expect(V4Corner.one ? V4Corner.tile(4, side: 40) == 10 : V4Corner.tile(4, side: 40) == 4)
    }
}
#endif
