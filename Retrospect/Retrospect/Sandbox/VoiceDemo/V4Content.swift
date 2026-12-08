//
//  V4Content.swift
//  Retro Demo (DEBUG only): voice journal v4's sample sessions, word for word from the v4 prototype
//  (pipeline/plans/voice-journal-v4-3dec/proto/s1-base.js: J, JNEW, SHOWS), and what Retro is told about them.
//  A session is an article about his life, read to him like a podcast (F655). Dummy data; nothing is looked up.
//
#if DEBUG
import Foundation

enum V4Scene: String, CaseIterable, Sendable {
    case dusk, path, desk, sea, table, road
}

/// A picture: a still, or a clip with its length.
struct V4Media: Hashable, Sendable {
    var scene: V4Scene
    var clip: String?
    /// N27: where and when the top picture is from, said on it in 76 A, so it is never a picture with no reason.
    var place: String?
}

enum V4Block: Hashable, Sendable {
    case paragraph(String)
    case figure(V4Media, caption: String)
}

/// 76 / N24 (7 Dec, "the container that's going to hold the person's most important things, like all their tweets
/// and research and behavior patterns and other images and clips"): one thing the written piece carries, as a card
/// after the paragraph it supports. One family, seven kinds. Dummy data; nothing is looked up.
struct V4Card: Hashable, Sendable {
    enum Kind: String, CaseIterable, Hashable, Sendable { case clip, post, pattern, photo, source, quote, episode }
    /// N24: posts are his own or ones he saved from others; sources are ones he saved or ones Retro brought from
    /// the web, and the card always says which.
    enum Origin: String, Hashable, Sendable { case own, saved, web }

    let kind: Kind
    /// The small line that names the kind: "clip · 0:12", "source · from the web".
    let label: String
    var title: String?
    /// The words: a caption, a post's text, a quote, what a pattern or a source means.
    let line: String
    var scene: V4Scene?
    var length: String?
    var origin: Origin?
    /// A post's author, and the real handle (N24: shown for his own and for saved ones).
    var name: String?
    var handle: String?
    /// A source's site name (N24: every source card shows where it is from). A quote's "from" line.
    var site: String?
    /// A pattern: how many days, which of them are lit (0 the oldest), and the words under its two ends.
    var days = 0
    var lit: [Int] = []
    var ends: [String] = []
    /// N27 (7 Dec, "the information ... necessary to make sense of why they're seeing an image or a video"): why
    /// this card is under this paragraph, in Retro's words. Posts and quotes carry it here (their `line` is the
    /// thing itself); pictures, sources and patterns say it in their `line`.
    var why: String?

    /// N27: the same card with its reason.
    func because(_ reason: String) -> V4Card {
        var card = self
        card.why = reason
        return card
    }

    static func clip(_ scene: V4Scene, length: String, title: String? = nil, line: String) -> V4Card {
        V4Card(kind: .clip, label: "clip · \(length)", title: title, line: line, scene: scene, length: length)
    }

    static func photo(_ scene: V4Scene, when: String? = nil, line: String) -> V4Card {
        V4Card(kind: .photo, label: when.map { "photo · \($0)" } ?? "photo", line: line, scene: scene)
    }

    static func episode(_ scene: V4Scene, length: String, title: String, line: String) -> V4Card {
        V4Card(kind: .episode, label: "your episode · \(length)", title: title, line: line, scene: scene, length: length)
    }

    /// N24: his own post or one he saved from someone else, with the handle it was posted under.
    static func post(_ origin: Origin, when: String, name: String, handle: String, text: String) -> V4Card {
        V4Card(kind: .post, label: (origin == .own ? "your post" : "saved post") + " · \(when)", line: text, origin: origin, name: name, handle: handle)
    }

    /// N24: a source he saved, or one Retro brought from the web; the label says which and the site is named.
    static func source(_ origin: Origin, title: String, site: String, line: String) -> V4Card {
        V4Card(kind: .source, label: "source · " + (origin == .web ? "from the web" : "saved"), title: title, line: line, origin: origin, site: site)
    }

    /// N24: a quote is a line he saved from someone else. His own live words are never a card in the writing;
    /// they are only in the folded conversation.
    static func quote(when: String, from: String, text: String) -> V4Card {
        V4Card(kind: .quote, label: "quote · saved \(when)", line: text, origin: .saved, site: from)
    }

    static func pattern(_ span: String, days: Int, lit: [Int], ends: [String], line: String) -> V4Card {
        V4Card(kind: .pattern, label: "pattern · \(span)", line: line, days: days, lit: lit, ends: ends)
    }

    /// 76: a figure of today's page is a photo or clip card in the container.
    init(figure media: V4Media, caption: String) {
        if let length = media.clip {
            self = V4Card.clip(media.scene, length: length, line: caption)
        } else {
            self = V4Card.photo(media.scene, line: caption)
        }
    }

    /// 76: what Retro shows while he talks is the same card, landing under the sentence he is saying. His own
    /// words are not a card (N24), so that kind gives none.
    init?(show: V4Show) {
        let kind: Kind
        switch show.kind {
        case .image: kind = .photo
        case .clip: kind = .clip
        case .episode: kind = .episode
        case .article: kind = .source
        case .ownWords: return nil
        }
        self.init(kind: kind, label: show.label, title: show.title, line: show.why, scene: show.scene, length: show.length,
                  origin: kind == .source ? .saved : nil)
    }

    init(kind: Kind, label: String, title: String? = nil, line: String, scene: V4Scene? = nil, length: String? = nil,
         origin: Origin? = nil, name: String? = nil, handle: String? = nil, site: String? = nil,
         days: Int = 0, lit: [Int] = [], ends: [String] = []) {
        self.kind = kind
        self.label = label
        self.title = title
        self.line = line
        self.scene = scene
        self.length = length
        self.origin = origin
        self.name = name
        self.handle = handle
        self.site = site
        self.days = days
        self.lit = lit
        self.ends = ends
    }

    /// The picture kinds are drawn by the thread's own print (`V4ShowPrint`), so D1's paper pick reaches them too.
    var show: V4Show? {
        switch kind {
        case .photo: V4Show(kind: .image, label: label, title: title, why: line, scene: scene)
        case .clip: V4Show(kind: .clip, label: label, title: title, why: line, scene: scene, length: length)
        case .episode: V4Show(kind: .episode, label: label, title: title, why: line, scene: scene, length: length)
        case .post, .pattern, .source, .quote: nil
        }
    }

    /// What VoiceOver says: the kind first, then who or where it is from, then the words. One element a card.
    var spoken: String {
        var parts = [label]
        if let title { parts.append(title) }
        if kind == .post, let name, let handle { parts.append("\(name), \(handle)") }
        if kind == .pattern { parts.append("\(lit.count) of \(days) days") }
        parts.append(line)
        if let site { parts.append(kind == .quote ? site : "from \(site)") }
        if let why { parts.append(why) }
        return parts.joined(separator: ". ")
    }

    /// The card as one plain line, for Retro.
    var told: String {
        var parts = [label]
        if let title { parts.append(title) }
        if let handle { parts.append(handle) }
        if let site { parts.append(site) }
        parts.append(line)
        return "(" + parts.joined(separator: ", ") + ")"
    }
}

struct V4Chapter: Hashable, Sendable {
    let at: String
    let heading: String
    let marker: V4Scene
    let blocks: [V4Block]
    /// 76 / N24: the cards after a paragraph, by that paragraph's place in `blocks`. Today's page does not draw them.
    var cards: [Int: [V4Card]] = [:]
}

/// What Retro shows in the thread (F636): one family of prints.
struct V4Show: Hashable, Sendable {
    enum Kind: Hashable, Sendable { case image, clip, episode, article, ownWords }
    let kind: Kind
    let label: String
    var title: String?
    let why: String
    var scene: V4Scene?
    var length: String?
}

struct V4Session: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let day: String
    let time: String
    let minutes: Int
    /// The card's art when there is no picture (RArtworkRecipes).
    let art: String
    var isNew = false
    var sub: String?
    let lead: V4Media?
    let lede: String
    let chapters: [V4Chapter]
    /// The conversation that already happened (earlier sessions): (isRetro, paragraphs).
    var conversation: [(Bool, [String])] = []
    /// S1 A: one line Retro keeps from a session saved today, under the tile's title (it whooshes in as the tile lands).
    var recap: String?
    /// 76: the heading of the chapter Retro writes while he talks (sample; the live model would name it).
    var liveHeading: String?

    static func == (lhs: V4Session, rhs: V4Session) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var meta: String { sub ?? "\(day) \(time) · \(minutes) min" }
    /// S4 A: a new journal's tile before anything is in it.
    var isBlank: Bool { id.hasPrefix("blank-") }

    /// The pictures on the card's fan: the lead, then figures, at most three.
    var prints: [V4Media] {
        var all: [V4Media] = lead.map { [$0] } ?? []
        for chapter in chapters {
            for block in chapter.blocks {
                if case let .figure(media, _) = block { all.append(media) }
            }
        }
        return Array(all.prefix(isNew ? 1 : 3))
    }

    /// The page as read aloud: "Here's what's going on.", the lede, then every paragraph.
    var readSentences: [String] {
        var text = [V4.opening, lede]
        for chapter in chapters {
            for block in chapter.blocks {
                if case let .paragraph(p) = block { text.append(p) }
            }
        }
        return text.flatMap(V4.sentences)
    }

    /// The article as plain text, for Retro.
    var articleText: String {
        var parts = ["Title: \(title) (\(meta))", V4.opening, lede]
        for chapter in chapters {
            parts.append("[\(chapter.at)] \(chapter.heading)")
            for (offset, block) in chapter.blocks.enumerated() {
                switch block {
                case let .paragraph(p): parts.append(p)
                case let .figure(_, caption): parts.append("(picture: \(caption))")
                }
                // 76: in the container Retro is told what sits under each paragraph, so he can point at it
                if V4Container.current == .cards { parts += (chapter.cards[offset] ?? []).map(\.told) }
            }
        }
        return parts.joined(separator: "\n")
    }
}

enum V4 {
    static let opening = "Here’s what’s going on."

    // MARK: Saving a session (S1 A)

    /// The session a page saves when it ends with something of his in it: a new tile at the top of "earlier".
    /// The ready session keeps its article; a new journal is its own words. `index` keeps each save's id apart.
    @MainActor
    static func saved(from run: V4Run, index: Int, at date: Date = Date()) -> V4Session {
        let source = run.session
        let said = run.turns.map { ($0.isRetro, $0.paragraphs) }
        let his = run.turns.first { !$0.isRetro }?.paragraphs.joined(separator: " ") ?? ""
        let time = date.formatted(.dateTime.hour().minute()).lowercased()
        return V4Session(
            id: "saved-\(index)", title: source?.title ?? "new journal", day: "today", time: time, minutes: run.minutes,
            art: source?.art ?? "weekly", lead: source?.lead, lede: source?.lede ?? his, chapters: source?.chapters ?? [],
            conversation: (source?.conversation ?? []) + said,
            recap: source?.isNew == true ? readyRecap : recap(of: his), liveHeading: source?.liveHeading
        )
    }

    /// S4 A: the blank tile a new journal is born in, before anything is said.
    static func blank(index: Int, at date: Date = Date()) -> V4Session {
        V4Session(id: "blank-\(index)", title: "new journal", day: "today", time: date.formatted(.dateTime.hour().minute()).lowercased(),
                  minutes: 0, art: "weekly", lead: nil, lede: "", chapters: [])
    }

    /// What Retro keeps from the ready session (the S1 prototype's line).
    static let readyRecap = "one thing before the phone."

    /// A new journal's recap: his own first words, at most six.
    static func recap(of words: String) -> String {
        let all = words.split(separator: " ")
        let line = all.prefix(6).joined(separator: " ")
        return all.count > 6 ? line + "…" : line
    }

    /// Splits a paragraph into sentences the way the prototype does (after . ? !).
    static func sentences(_ text: String) -> [String] {
        var out: [String] = []
        var current = ""
        let chars = Array(text)
        for (index, char) in chars.enumerated() {
            current.append(char)
            if ".?!".contains(char), index + 1 < chars.count, chars[index + 1] == " " {
                out.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            }
        }
        let rest = current.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { out.append(rest) }
        return out
    }

    // MARK: The sessions

    static let ready = V4Session(
        id: "new", title: "smaller mornings", day: "new", time: "ready", minutes: 6, art: "weekly", isNew: true,
        sub: "a coaching session · from yesterday’s walk", lead: V4Media(scene: .path, place: "the path by the park, yesterday"),
        lede: "Yesterday you walked home and decided on smaller mornings: one thing before the phone, then the day. This morning was the first try.",
        chapters: [
            V4Chapter(at: "this morning", heading: "day one", marker: .dusk, blocks: [
                .paragraph("You were up at seven, and the phone stayed in the kitchen until eight. That is an hour you have not had to yourself since the summer, and you did not fill it with anything clever."),
                .figure(V4Media(scene: .desk), caption: "The kitchen, 7:04 this morning. The phone stayed here until eight."),
                .paragraph("It is one morning, so I would not call it a habit yet. But it is the first day this week that started with you and not with the screen."),
            ], cards: [
                // 76 / N24: sample cards, one of every kind across this session (the photo is the figure above)
                0: [.pattern("the last 14 mornings", days: 14, lit: [13], ends: ["two weeks ago", "today"],
                             line: "The phone stayed out of the bedroom on 1 of 14 mornings: this one.")],
                2: [
                    .source(.web, title: "Morning light and the body clock", site: "sleepnotes.example (sample)",
                            line: "Why ten minutes outside early can move the evening earlier too. I brought it because your one thing may be a walk, and it could help the late nights as well."),
                    .post(.saved, when: "2 Dec", name: "Slow Mornings", handle: "@slowmornings (sample)",
                          text: "the first hour sets the tone. give it to yourself before you give it to anyone else.")
                        .because("You saved this on 2 Dec, five days before you decided on smaller mornings."),
                ],
            ]),
            V4Chapter(at: "today", heading: "the one thing", marker: .road, blocks: [
                .paragraph("Yesterday you said there should be one thing before the phone, and you never said what it was. So that is where I would like to start. What was the one thing?"),
            ], cards: [
                0: [
                    .clip(.dusk, length: "0:12", line: "The bridge, 6:20 pm yesterday, just before the idea came. The one thing may already be in it: you were walking."),
                    .quote(when: "30 Nov", from: "a line you underlined (sample)", text: "Begin the day before the day begins on you.")
                        .because("You underlined this on 30 Nov. It is the one thing, in someone else’s words."),
                    .episode(.dusk, length: "4 min", title: "the walk home before dark", line: "Four minutes of yesterday’s walk, where smaller mornings started, if you want to hear it again."),
                ],
            ]),
        ],
        liveHeading: "the one thing, answered"
    )

    static let earlier: [V4Session] = [
        V4Session(
            id: "walk", title: "the walk home before dark", day: "today", time: "6:41 pm", minutes: 4, art: "evening",
            lead: V4Media(scene: .dusk, clip: "0:12", place: "the bridge, 6:20 pm"),
            lede: "You left before dark for the first time this week, and somewhere on the walk home an idea about mornings came loose.",
            chapters: [
                V4Chapter(at: "6:12 pm", heading: "leaving before dark", marker: .dusk, blocks: [.paragraph("You closed the laptop at six with the list half done, which is not like you. The walk felt long in a good way. You said the light was the reason, and that you had forgotten the street has a colour at this hour.")], cards: [
                    // 76 / N24: the prototype's sample cards (batch5-7dec/76/proto/scene.js CARDS)
                    0: [.pattern("the last 14 evenings", days: 14, lit: [10, 12, 13], ends: ["two weeks ago", "this week"],
                                 line: "Left before dark on 3 of the last 14 evenings, all of them this week. That is the “not like you”: before Monday, you worked past dark.")],
                ]),
                V4Chapter(at: "6:20 pm", heading: "the bridge", marker: .sea, blocks: [.paragraph("You stopped on the bridge and stayed a while. You told me you had not stood still outside since the summer, and that it felt strange to do nothing with your hands.")], cards: [
                    0: [
                        .clip(.dusk, length: "0:12", line: "The bridge, 6:20 pm, the clip at the top of this page: twelve seconds of the street while you stood still."),
                        .post(.own, when: "6:24 pm", name: "you", handle: "@you (sample)",
                              text: "stood on the bridge for ten minutes doing nothing with my hands. forgot the street has a colour at this hour.")
                            .because("You posted this four minutes later. It is the same moment, in your own words."),
                    ],
                ]),
                V4Chapter(at: "6:30 pm", heading: "smaller mornings", marker: .path, blocks: [
                    .paragraph("The idea you kept turning over is a small one: one thing before the phone, then the day."),
                    .figure(V4Media(scene: .path), caption: "The path by the park, 6:30 pm. This is where you first said “mornings”, the idea this whole session is about."),
                    .paragraph("You were not asking for a routine. You were asking for the first ten minutes back, and you said it twice to make sure I had it."),
                ]),
                V4Chapter(at: "6:34 pm", heading: "what gets in the way", marker: .table, blocks: [.paragraph("The phone is on the pillow. You named that yourself, and laughed, and then went quiet, because it is the whole problem in one sentence.")]),
                V4Chapter(at: "6:38 pm", heading: "what it would take", marker: .desk, blocks: [.paragraph("A charger in the kitchen. Shoes by the door. Nothing else. You were firm about the nothing else, so I have written it down the way you said it.")], cards: [
                    0: [.source(.saved, title: "Where the charger lives", site: "habitnotes.example (sample)",
                                line: "You saved this in October: move the charger, and the phone follows it. It is tonight’s plan, two months before you made it.")],
                ]),
                V4Chapter(at: "6:41 pm", heading: "four days", marker: .road, blocks: [
                    .paragraph("You want to try it for four days and see what holds."),
                    .figure(V4Media(scene: .desk), caption: "Your desk at home, 6:41 pm, where you settled on four days."),
                    .paragraph("Four is short enough to start tomorrow and long enough to learn something."),
                ], cards: [
                    2: [.episode(.road, length: "6 min", title: "smaller mornings", line: "Tonight’s plan in six minutes, for tomorrow before the phone.")],
                ]),
            ],
            conversation: [
                (false, ["ok so I walked home today instead of the train, and I kept thinking about mornings."]),
                (true, ["I have it: one thing before the phone. You have circled this all week, and tonight it had a shape for the first time, perhaps because you were outside when you said it.", "So before we plan anything, what is the one thing?"]),
                (false, ["the walk, I think. even ten minutes."]),
                (true, ["Ten minutes, before the phone. I’ve written it down as the first line of tomorrow, in your words."]),
            ]
        ),
        V4Session(
            id: "spring", title: "what I want from spring", day: "yesterday", time: "8:05 am", minutes: 4, art: "morning",
            lead: V4Media(scene: .road),
            lede: "You talked about spring for four minutes yesterday morning, and three wishes kept coming back.",
            chapters: [
                V4Chapter(at: "8:05 am", heading: "three things, twice", marker: .road, blocks: [.paragraph("Three things came up twice: more time outside, the half marathon, and fewer late calls. You did not rank them. You listed them quickly, the way people do when they already know the order.")]),
                V4Chapter(at: "8:07 am", heading: "the one with a date", marker: .path, blocks: [.paragraph("The run is the one with a date on it. The other two are habits, not plans yet, and you seemed relieved when I said so.")]),
                V4Chapter(at: "8:08 am", heading: "outside", marker: .sea, blocks: [
                    .paragraph("Outside means the coast, mostly. You said it twice without noticing."),
                    .figure(V4Media(scene: .sea, clip: "0:08"), caption: "The coast road in March, from your camera roll. Eight seconds of it."),
                    .paragraph("When you describe a good week, it has salt in it somewhere. That is worth knowing before you plan the spring."),
                ]),
                V4Chapter(at: "8:09 am", heading: "a first step", marker: .desk, blocks: [.paragraph("You said you would look at the training plan on Saturday. It is a small promise, and it is the only one you made.")]),
            ],
            conversation: [
                (false, ["spring. I think I want to be outside more."]),
                (true, ["Outside more. I heard that under all three wishes yesterday, even the one about late calls.", "I’ll listen for what it means to you this week, and bring it back when it shows up."]),
            ]
        ),
        V4Session(
            id: "sunday", title: "a slow sunday, on purpose", day: "sun", time: "5:20 pm", minutes: 6, art: "calls",
            lead: V4Media(scene: .table),
            lede: "You gave yourself a Sunday with nothing in it, and for once you did not apologise for it.",
            chapters: [
                V4Chapter(at: "11:00 am", heading: "the first real meal", marker: .table, blocks: [.paragraph("A slow day on purpose. Laundry, and the first real meal of the week, eaten at the table and not standing up. You told me what was in it as if it were news.")]),
                V4Chapter(at: "3:40 pm", heading: "a long call", marker: .sea, blocks: [
                    .paragraph("A long call with your sister, an hour and ten minutes, mostly about nothing."),
                    .figure(V4Media(scene: .sea), caption: "The sea wall, 3:40 pm. You walked while you talked."),
                    .paragraph("You said the quiet afterwards felt earned. I would keep that word."),
                ]),
            ],
            conversation: [
                (false, ["today was slow, on purpose."]),
                (true, ["On purpose. Good. That is the part I would keep: you chose it before the day began, so nothing had to be finished for it to count."]),
            ]
        ),
        V4Session(
            id: "planning", title: "after the planning call", day: "fri", time: "4:10 pm", minutes: 3, art: "weeklyLibrary",
            lead: V4Media(scene: .desk),
            lede: "The plan moved by two weeks on Friday, and your first feeling was not the one you expected.",
            chapters: [
                V4Chapter(at: "4:10 pm", heading: "two weeks", marker: .desk, blocks: [.paragraph("The plan moved by two weeks and you are relieved, not annoyed. You noticed that yourself, halfway through telling me, and stopped to say it again.")]),
                V4Chapter(at: "4:12 pm", heading: "one next step", marker: .table, blocks: [.paragraph("What you need now is one clear next step, written down before Monday. Not the whole plan. One line you can do first.")]),
            ],
            conversation: [
                (false, ["so the plan moved and honestly I am relieved."]),
                (true, ["Relieved. I’ll remember that it was relief, because it tells me the old date was costing you more than you had said."]),
            ]
        ),
        V4Session(
            id: "helped", title: "things that helped this week", day: "thu", time: "9:15 pm", minutes: 2, art: "first",
            lead: nil,
            lede: "It was a heavy week, and three small things carried more of it than you gave them credit for.",
            chapters: [
                V4Chapter(at: "9:15 pm", heading: "what helped", marker: .path, blocks: [.paragraph("Lists made the night before. Walking between meetings. Saying no once. None of them took more than ten minutes, and each one gave you back an hour.")]),
            ],
            conversation: [
                (false, ["what helped. lists, I think."]),
                (true, ["Lists, the night before. That one came up first, so I would start there next week."]),
            ]
        ),
        V4Session(
            id: "sleep", title: "a note on sleep and the phone", day: "wed", time: "11:30 pm", minutes: 5, art: "brief",
            lead: V4Media(scene: .table),
            lede: "You have gone to bed later than you meant three nights running, and you already suspect why.",
            chapters: [
                V4Chapter(at: "11:30 pm", heading: "three nights", marker: .table, blocks: [.paragraph("Later than you meant, three nights running. The phone is the pattern: it comes to bed with you, and it is the last thing you put down.")]),
            ],
            conversation: [
                (false, ["I keep going to bed late."]),
                (true, ["Three nights now. I do not think it is about sleep. Want to look at why?"]),
            ]
        ),
    ]

    /// What Retro shows in the ready session's thread, in order: one per reply, between two paragraphs (F636).
    static let shows: [V4Show] = [
        V4Show(kind: .image, label: "photo · yesterday, 6:41 pm", why: "This is where you said “mornings”.", scene: .path),
        V4Show(kind: .clip, label: "clip · 0:42", title: "ten minutes round a block", why: "Ten minutes is this long. It is shorter than it sounds.", scene: .road, length: "0:42"),
        V4Show(kind: .episode, label: "your episode · 6 min", title: "smaller mornings", why: "I made this from yesterday. It is for tomorrow, before the phone.", scene: .dusk),
    ]

    /// The ready session as designed (JNEW's conversation), for the preview without an OpenAI key: Retro reads the
    /// page, he answers, and each of Retro's replies shows him one thing between two paragraphs.
    struct ScriptTurn: Hashable, Sendable {
        let isRetro: Bool
        let paragraphs: [String]
        var show: Int?
        let seconds: Double
    }

    /// S4 A, filming only (`-DemoFreshSpeech`): he talks into the blank journal and Retro answers once.
    static let freshScript: [ScriptTurn] = [
        ScriptTurn(isRetro: false, paragraphs: ["I finally fixed the bike chain today. took me an hour and two videos"], seconds: 3.2),
        ScriptTurn(isRetro: true, paragraphs: ["An hour well spent. What made today the day you did it?"], seconds: 0),
    ]

    static let readyScript: [ScriptTurn] = [
        ScriptTurn(isRetro: false, paragraphs: ["oh, my Band-Aid is still out there. I should go get that. I shouldn’t litter."], seconds: 4.0),
        ScriptTurn(isRetro: true, paragraphs: ["Go and get it. I’ll keep our place. While you are out there, look at the path: it is where this whole idea began, with you half talking to yourself about how the day gets taken before it starts.", "You were not planning anything then. You were only walking, and that may be the point."], show: 0, seconds: 4.6),
        ScriptTurn(isRetro: false, paragraphs: ["ok. got it. the one thing was the walk, round the block."], seconds: 3.0),
        ScriptTurn(isRetro: true, paragraphs: ["Then the walk comes first. It is the smallest version of what you described yesterday: outside, moving, before anyone has asked you for anything.", "Ten minutes round the block, then the kitchen, then the phone. Same again tomorrow?"], show: 1, seconds: 4.6),
        ScriptTurn(isRetro: false, paragraphs: ["yes. tomorrow."], seconds: 1.4),
        ScriptTurn(isRetro: true, paragraphs: ["Tomorrow, then. I have put yesterday’s walk and this morning together as a short episode, so the first voice you hear tomorrow is your own plan and not the news.", "I’ll be here."], show: 2, seconds: 3.6),
    ]

    // MARK: What Retro is told

    enum Way: Hashable, Sendable { case read, goOver, talk, fresh }

    /// What Retro is asked for one session, one way in.
    static func brief(_ session: V4Session?, _ way: Way) -> DemoVoiceSession.Brief {
        let text = instructions(for: session)
        let title = session.map { "“\($0.title)”" } ?? "a new journal"
        switch way {
        case .read:
            return DemoVoiceSession.Brief(instructions: text, opener: "", readText: session?.readSentences.joined(separator: " "))
        case .goOver:
            return DemoVoiceSession.Brief(instructions: text, opener: "He came back to \(title) and asked you to go over it with him. Take it one chapter at a time: two or three plain sentences each, in your own words, then pause and ask what he makes of it before going on. Start with the first chapter now.")
        case .talk:
            return DemoVoiceSession.Brief(instructions: text, opener: "He came back to \(title) to carry on. Say one short sentence that picks up where you two left off, then ask him one question.")
        case .fresh:
            // S4 A (N4.3): the new journal is blank; Retro doesn't speak first. It waits for him, then answers.
            return DemoVoiceSession.Brief(instructions: text + "\n\nHe just opened a new, blank journal. Don't speak first: wait for him, then answer what he says in one or two warm sentences.", opener: "")
        }
    }

    static func instructions(for session: V4Session?, today: Date = Date()) -> String {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_GB")
        day.dateFormat = "EEEE d MMMM, h:mm a"
        let others = ([ready] + earlier).filter { $0.id != session?.id }.map(\.articleText).joined(separator: "\n\n")
        let said = (session?.conversation ?? []).map { ($0.0 ? "Retro: " : "Him: ") + $0.1.joined(separator: " ") }.joined(separator: "\n")
        let this = session.map { "# This session: “\($0.title)”\n\($0.articleText)" + (said.isEmpty ? "" : "\n\nWhat you two said after it last time:\n\(said)") } ?? "# This session\nA new journal entry, just started. Nothing in it yet."
        let showLines = session?.isNew == true ? """

        # What the app shows him while you talk
        After the article, each of your next three replies has a print shown under its first paragraph, in this order. Refer to it naturally, in one short line, as if you placed it there:
        1. A photo of the path by the park, yesterday 6:41 pm: "This is where you said mornings."
        2. A 42-second clip, "ten minutes round a block": "Ten minutes is this long. It is shorter than it sounds."
        3. His own episode, "smaller mornings", 6 min, made from yesterday's walk and this morning, for tomorrow before the phone.
        """ : ""
        return """
        You are Retro, the voice of Retrospect, a private journal that writes him articles about his own life and reads them to him, like a podcast he can answer. It is \(day.string(from: today)) for him. This is a live spoken session on his phone.

        # Who you are
        - Warm, direct, unhurried. You talk like the essays below: plain sentences, concrete details from his life, no hype.
        - You are not a person. If asked, say plainly you are an AI inside Retrospect and that you only know what he has told the journal.
        - A companion, not a therapist: no diagnosis, no unasked advice.

        # How you speak
        - Retro's side is essay prose: when you reply, speak in one or two short paragraphs, then stop and leave him room. He should talk more than you.
        - Ask more than tell. Reflect the meaning behind what he said, never just repeat it. Now and then check: "did I get that right?"
        - Patterns, and where they could lead, only as kind questions with their evidence. Never predict.
        - Praise only what he actually did.
        - Use his own words and the time he said them. Never invent a fact, a time or a quote. If it is not below, say you don't have it yet and ask.
        - If he talks over you, stop and listen.
        - If he says anything about crisis or self-harm, stop, respond with care, and point him to real help.

        \(this)
        \(showLines)

        # His other sessions (his life, as the journal knows it)
        \(others)
        """
    }
}
#endif
