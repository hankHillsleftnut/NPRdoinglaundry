//
//  V4Container.swift
//  Retro Demo (DEBUG only): 76 (7 Dec, 76.1: "Is this ready to be the container that's going to hold the person's
//  most important things, like all their tweets and research and behavior patterns and other images and clips of
//  videos"; 76.2: "it's going to be a written content that's like really important ... that has clips and images and
//  other relevant things"). Option A, his pick (N24): the written summary first; every clip, post, pattern, photo,
//  source, quote and episode is a card after the paragraph it supports; the conversation folds to one line at the
//  end, "how this was made · N turns"; live, Retro writes a new chapter at the end of the written piece and a card
//  he names lands under the paragraph he is saying. His own live words are only in the folded conversation (N24).
//  Chosen only by `-DemoContainer today|A` (default today, until it is graded). batch5-7dec/76/NOTES §4, §5.
//  Also here: journal A / N24, `-DemoJournalWrite today|A`: in a new journal Retro writes on the page only once.
//  Nothing new moves: cards and lines arrive with the lock's line arrival (the podcast cards' arrival, R1), spaces
//  open on `RMotion.gentle`, the fold's chevron turns on `RMotion.snappy`. D designed, O ours, M measured.
//
#if DEBUG
import SwiftUI

enum V4Container: String, CaseIterable {
    /// Today: the article with its stills, then the whole conversation under it.
    case today
    /// 76 A: the written piece carries its cards; the conversation is one folded line at the end.
    case cards = "A"

    static let flag = "-DemoContainer"

    static let current = read(ProcessInfo.processInfo.arguments)

    /// The container a launch asked for; anything missing or unknown is today.
    static func read(_ args: [String]) -> V4Container {
        guard let index = args.firstIndex(of: flag), index + 1 < args.count else { return .today }
        let asked = args[index + 1].lowercased()
        return allCases.first { $0.rawValue.lowercased() == asked } ?? .today
    }

    /// N24 ("76-label A"): the fold's one line, with the real number of turns.
    static func foldLabel(_ turns: Int) -> String {
        "how this was made · \(turns) " + (turns == 1 ? "turn" : "turns")
    }

    /// The turns under the fold: the conversation that already happened and what was said or typed since, his and
    /// Retro's. A turn with no words yet (Retro's answer before its first burst) is not counted.
    static func turns(past: [(Bool, [String])], live: [V4Run.Turn]) -> Int {
        past.count + live.filter { !$0.paragraphs.joined().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
    }

    /// What Retro wrote while they talked: his replies, in order. His own words are never in the writing (N24).
    static func written(_ live: [V4Run.Turn]) -> [V4Run.Turn] {
        live.filter { $0.isRetro && !$0.paragraphs.joined().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// The cards after one block of a chapter, in order (N24 "76-place A": after the paragraph they support). A
    /// figure of today's page is itself a photo or clip card.
    static func cards(after offset: Int, in chapter: V4Chapter) -> [V4Card] {
        chapter.cards[offset] ?? []
    }
}

/// Journal A / N24 ("New journal: when Retro writes on the page · A: only the first turn"). Today every reply of
/// Retro's in a new journal is drawn the same way, in the page's own column. A: only his first reply is written onto
/// the page (inked word by word, typed or spoken); from the second on a reply arrives whole, as a line of the thread.
enum V4JournalWrite: String, CaseIterable {
    case today
    case firstTurn = "A"

    static let flag = "-DemoJournalWrite"

    static let current = read(ProcessInfo.processInfo.arguments)

    static func read(_ args: [String]) -> V4JournalWrite {
        guard let index = args.firstIndex(of: flag), index + 1 < args.count else { return .today }
        let asked = args[index + 1].lowercased()
        return allCases.first { $0.rawValue.lowercased() == asked } ?? .today
    }

    /// Whether Retro's reply number `index` (0 is his first) is written onto the page.
    func onPage(reply index: Int) -> Bool {
        self == .today || index == 0
    }

    /// The first reply on the page always inks in, spoken or typed (S4 rule 17: "its words written as it speaks").
    /// Today a spoken reply does not, so today keeps what the turn itself says.
    func inks(reply index: Int, written: Bool) -> Bool {
        self == .firstTurn ? index == 0 : written
    }
}

extension V4Look {
    // 76 A: the container's values (NOTES §4 S3, S6, S9 to S11)
    /// S10: while live the newest line is kept about 560 of the screen's 874 down, above the bar (D).
    static let liveLine: CGFloat = 0.64 // literal-ok: 76 NOTES S10, 560 of 874
    /// S9: what was just written keeps its wash for 0.3 s after the last word, then it fades over 1.2 s (D, O-0795).
    static let washHold = 0.3 // literal-ok: 76 NOTES S9, designed
    static let washFade = 1.2 // literal-ok: 76 NOTES S9, designed
    /// S11: the fold's row is 48 tall (D).
    static let foldRow = RDimension.space12
    /// The fold's chevron: right when folded, a quarter turn down when open (D).
    static let foldTurn: Double = 90 // literal-ok: a quarter turn, in degrees
    /// A grey on a print's paper (a post's avatar, a pattern's unlit days): the print's ink at 9% (D, NOTES §9).
    static let paperTint = 0.09 // literal-ok: 76 NOTES §9, the prototype's print-ink tint
    /// A pattern's day: corner 4, 4 apart (D, the prototype's 18 squares).
    static let dayRadius = printRadius
    /// The labels' tracking, as every 12 label in the demo (O).
    static let labelTracking: CGFloat = 0.2 // literal-ok: the demo's label tracking, as V4ShowPrint
    /// A paper card's contact and cast shadows, the thread print's own (O, V4ShowPrint).
    static let cardContactBlur: CGFloat = 0.75 // literal-ok: the thread print's contact shadow
    static let cardContactDrop: CGFloat = 1 // literal-ok: the thread print's contact shadow
    static let cardCastBlur: CGFloat = 7 // literal-ok: the thread print's cast shadow
    static let cardCastDrop: CGFloat = 6 // literal-ok: the thread print's cast shadow
}

/// N25 (7 Dec, "they should all have the same corner radius as the top image at the top of the session"): in 76 A
/// every card-sized surface in the session takes the top image's radius, and what sits inside a card at an inset
/// takes the concentric radius (outer minus inset). Today keeps its radii. pipeline/RADIUS-AND-SURFACES.md.
enum V4Corner {
    /// Whether the session draws with one radius (76 A only).
    static let one = V4Container.current == .cards

    /// The session's one surface radius: the top image's (`V4Look.tileRadius`, 20).
    static let surface = V4Look.tileRadius

    /// The smallest corner a nested shape keeps, so an inset as deep as the radius never goes square (the
    /// demo's print corner, 4).
    static let floor = V4Look.printRadius

    /// A card-sized surface: the session's one radius in 76 A, `today` otherwise.
    static func card(_ today: CGFloat) -> CGFloat {
        one ? surface : today
    }

    /// A shape inset `inset` inside a card: concentric with it in 76 A (outer minus inset, never under `floor`),
    /// `today` otherwise.
    static func inner(_ today: CGFloat, inset: CGFloat) -> CGFloat {
        one ? concentric(surface, inset: inset) : today
    }

    /// The corner of a shape `inset` inside one with corner `outer`: outer minus inset, never under `floor`.
    static func concentric(_ outer: CGFloat, inset: CGFloat) -> CGFloat {
        max(outer - inset, floor)
    }

    /// N26 (R3): a small tile far from its card's corner (the source glyph, 16 in) takes a quarter of its short
    /// side in 76 A, so it reads as one of the family and not as a sharp square; `today` otherwise.
    static func tile(_ today: CGFloat, side: CGFloat) -> CGFloat {
        one ? side / 4 : today
    }
}

// MARK: - Arrivals (Card arrival and Whoosh, 02 loved moments)

/// The lock's line arrival (F570: from 0.8 and a 7 blur, one critically damped 0.57 s spring; Reduce Motion: a
/// 160 ms fade) at a progress of 0 to 1. The podcast cards and the journal's lines arrive this way.
private struct V4Arriving: ViewModifier, Animatable {
    var progress: Double
    let reduceMotion: Bool

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let look = LockArrivalLook(.piece(0), progress: progress, reduceMotion: reduceMotion)
        content
            .scaleEffect(look.scale, anchor: .topLeading)
            .opacity(look.opacity)
            .blur(radius: look.blur)
    }
}

/// A part that is there once `shown`: it arrives `lead` seconds later, 55 ms after the part before it (S11). It
/// leaves on the fast fade.
struct V4Arrives: ViewModifier {
    let shown: Bool
    var order = 0
    var lead = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .modifier(V4Arriving(progress: shown ? 1 : 0, reduceMotion: reduceMotion))
            .animation(shown ? RMotion.lockArrival(.piece(reduceMotion ? 0 : order), after: lead, reduceMotion: reduceMotion)
                : RMotion.standard(RNumber.motionDurationFast), value: shown)
    }
}

/// A part placed while he watches (a card Retro names, the live chapter's heading): it lands once, when it is first
/// drawn, 60 ms after its space starts to open (S6, `V4Look.bornLead`).
struct V4Lands: ViewModifier {
    var order = 0
    var lead = V4Look.bornLead
    @State private var landed = false

    func body(content: Content) -> some View {
        content
            .modifier(V4Arrives(shown: landed, order: order, lead: lead))
            .onAppear { landed = true }
    }
}

/// Journal A / N24: a later reply of Retro's in a new journal arrives as a line of the thread does: it fades in
/// and rises 8 over `V4Look.lineArrive`. Reduce Motion: the fade alone.
struct V4ThreadLands: ViewModifier {
    @State private var landed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(landed ? 1 : 0)
            .offset(y: landed || reduceMotion ? RDimension.space0 : V4Look.pair)
            .animation(RMotion.standard(reduceMotion ? RNumber.motionDurationFast : V4Look.lineArrive), value: landed)
            .onAppear { landed = true }
    }
}

// MARK: - The cards

/// 76 A: one card in the written piece. One family (S4): the thread's print. A clip, a photo and an episode are
/// that print itself (`V4ShowPrint`); a post, a pattern, a source and a quote are words on the same paper, with the
/// same hairline and shadow, so D1's pick for the paper in dark (`-DemoPrint`) reaches every card.
/// VoiceOver: one element a card, its kind said first.
struct V4CardFace: View {
    let card: V4Card
    var asked = V4PrintLook.current
    @Environment(\.colorScheme) private var scheme
    /// N44: the look in this mode (E is bare in dark only)
    private var look: V4PrintLook { asked.resolved(dark: scheme == .dark) }

    private var dark: Bool { scheme == .dark }
    private var ink: V4PrintLook.Words { look.words(dark: dark, onPage: false) }
    private var tint: Color { ink.title.opacity(V4Look.paperTint) }

    var body: some View {
        Group {
            if let show = card.show {
                V4ShowPrint(show: show, asked: look)
            } else {
                paper
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(card.spoken)
    }

    private var paper: some View {
        VStack(alignment: .leading, spacing: RDimension.space0) {
            switch card.kind {
            case .post: post
            case .pattern: pattern
            case .source: source
            default: quote
            }
        }
        .padding(V4Look.tileInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .v4Paper(V4Corner.card(V4Look.figureRadius), look: look, dark: dark)
        .shadow(color: V4Look.contact, radius: V4Look.cardContactBlur, y: V4Look.cardContactDrop)
        .shadow(color: V4Look.cast, radius: V4Look.cardCastBlur, y: V4Look.cardCastDrop)
        // today the print is drawn as if in light; D1's ways follow the phone (as V4ShowPrint)
        .environment(\.colorScheme, look.forcedLight ? .light : scheme)
    }

    private var kind: some View {
        Text(card.label)
            .font(V4Look.geist(12, .medium))
            .tracking(V4Look.labelTracking)
            .foregroundStyle(ink.label)
    }

    private func words(_ text: String) -> some View {
        Text(text)
            .font(V4Look.geist(14))
            .lineSpacing(V4Look.inside - V4Look.optical / 2)
            .foregroundStyle(ink.why)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// A post: the kind, who posted it with the real handle (N24: his own and ones he saved), then its text.
    @ViewBuilder private var post: some View {
        kind
        HStack(spacing: V4Look.item) {
            Text((card.name ?? "").prefix(1).lowercased())
                .font(V4Look.geist(14, .medium))
                .foregroundStyle(ink.label)
                .frame(width: RDimension.sizeControlSmall, height: RDimension.sizeControlSmall)
                .background(tint, in: .circle)
            VStack(alignment: .leading, spacing: RDimension.space0) {
                Text(card.name ?? "")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink.title)
                Text(card.handle ?? "")
                    .font(V4Look.geist(12))
                    .foregroundStyle(ink.label)
            }
        }
        .padding(.top, V4Look.item)
        Text(card.line)
            .font(.subheadline)
            .lineSpacing(V4Look.inside)
            .foregroundStyle(ink.title)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, V4Look.item)
        reason
    }

    /// N27: why the card is here, under the thing itself, in the card's quieter words.
    @ViewBuilder private var reason: some View {
        if let why = card.why { words(why).padding(.top, V4Look.item) }
    }

    /// A pattern: one square a day, the days it happened lit, the two ends named, then what it means in one line.
    @ViewBuilder private var pattern: some View {
        kind
        HStack(spacing: V4Look.inside) {
            ForEach(0 ..< max(card.days, 1), id: \.self) { day in
                RShape.rect(V4Look.dayRadius)
                    .fill(card.lit.contains(day) ? V4Look.accent : tint)
                    .aspectRatio(V4Look.clipRest, contentMode: .fit)
            }
        }
        .padding(.top, V4Look.item)
        if card.ends.count == 2 {
            HStack {
                Text(card.ends[0])
                Spacer(minLength: V4Look.pair)
                Text(card.ends[1])
            }
            .font(V4Look.geist(12))
            .foregroundStyle(ink.label)
            .padding(.top, V4Look.inside)
        }
        words(card.line).padding(.top, V4Look.pair)
    }

    /// A source: the kind says where it came from (N24: from the web, or saved), its title, the site's name, and
    /// one line of why it is here. The glyph says the same thing again: a globe for the web, a bookmark for saved.
    @ViewBuilder private var source: some View {
        HStack(alignment: .top, spacing: V4Look.item) {
            Image(systemName: card.origin == .web ? "globe" : "bookmark")
                .font(V4Look.symbol(15, .medium))
                .foregroundStyle(ink.label)
                .frame(width: RDimension.sizeAvatarDefault, height: RDimension.sizeControlLarge)
                .background(tint, in: RShape.rect(V4Corner.tile(V4Look.printRadius, side: RDimension.sizeAvatarDefault)))
            VStack(alignment: .leading, spacing: RDimension.space0) {
                kind
                if let title = card.title {
                    Text(title)
                        .font(V4Look.ink(16))
                        .tracking(-V4Look.labelTracking / 2)
                        .foregroundStyle(ink.title)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, V4Look.inside)
                }
                if let site = card.site {
                    Text(site)
                        .font(V4Look.geist(12))
                        .foregroundStyle(ink.label)
                        .padding(.top, V4Look.optical)
                }
            }
        }
        words(card.line).padding(.top, V4Look.item)
    }

    /// A quote he saved from someone else (N24: never his own live words), set in the ink face, and where it is from.
    @ViewBuilder private var quote: some View {
        kind
        Text("“\(card.line)”")
            .font(V4Look.ink(22))
            .lineSpacing(V4Look.inkSpacing(22, 28))
            .tracking(-V4Look.labelTracking)
            .foregroundStyle(ink.title)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, V4Look.pair)
        if let from = card.site {
            Text(from)
                .font(V4Look.geist(12))
                .foregroundStyle(ink.label)
                .padding(.top, V4Look.pair)
        }
        reason
    }
}

// MARK: - What Retro writes while they talk

/// 76 A (S6 to S9): the chapter Retro writes while he talks, at the end of the written piece: its time, its heading,
/// then each reply as paragraphs. A card he names lands after the first paragraph of the reply that names it (N24:
/// no cap on how many). What was just written has a wash behind it that fades (O-0795).
struct V4LiveWriting: View {
    let turns: [V4Run.Turn]
    /// The session is running: the chapter is "now"; a line typed into a resting page is "added".
    let running: Bool
    var heading: String?
    /// The reply still being said or written, if any: it keeps the wash.
    var fresh: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: RDimension.space0) {
            Text(stamp)
                .font(V4Look.geist(12, .medium))
                .tracking(V4Look.labelTracking)
                .foregroundStyle(V4Look.label)
                .modifier(V4Lands(order: 0, lead: 0))
            if let heading {
                Text(heading)
                    .font(V4Look.ink(22))
                    .lineSpacing(V4Look.inkSpacing(22, 26))
                    .tracking(-V4Look.labelTracking)
                    .foregroundStyle(V4Look.text)
                    .padding(.top, V4Look.pair)
                    .modifier(V4Lands(order: 1, lead: 0))
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(Array(turns.enumerated()), id: \.element.id) { index, turn in
                let afterCard = index > 0 && turns[index - 1].showShown && turns[index - 1].show.flatMap(V4Card.init(show:)) != nil
                V4LiveReply(turn: turn, fresh: turn.id == fresh)
                    // S3: 12 between paragraphs, 24 under a card
                    .padding(.top, index == .zero ? V4Look.pair : (afterCard ? V4Look.group : V4Look.item))
                    .transition(.opacity.animation(RMotion.gentle))
            }
        }
        // S6: the space for a new reply opens on the gentle spring; its words ink in on their own clock
        .animation(reduceMotion ? nil : RMotion.gentle, value: turns.count)
    }

    private var stamp: String {
        let time = (turns.first?.began ?? Date()).formatted(.dateTime.hour().minute()).lowercased()
        return (running ? "now" : "added") + " · \(time)"
    }
}

/// One reply of Retro's in the written piece: its paragraphs 12 apart, the card it names after the first.
struct V4LiveReply: View {
    let turn: V4Run.Turn
    let fresh: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var card: V4Card? { turn.showShown ? turn.show.flatMap(V4Card.init(show:)) : nil }

    var body: some View {
        let card = self.card
        // the paragraph after the card's (S3: 24 under a card)
        let underCard = card == nil ? nil : turn.paragraphs.indices.dropFirst().first
        VStack(alignment: .leading, spacing: RDimension.space0) {
            ForEach(Array(turn.paragraphs.enumerated()), id: \.offset) { index, text in
                V4Sentences(sentences: [text], start: 0, current: nil)
                    .background {
                        // S9: the wash behind what was just written, a little wider than the words
                        RShape.rect(V4Look.pair)
                            .fill(V4Look.reading)
                            .padding(.horizontal, -V4Look.inside)
                            .opacity(fresh ? 1 : 0)
                            .animation(fresh ? RMotion.standard(RNumber.motionDurationFast)
                                : RMotion.standard(V4Look.washFade).delay(V4Look.washHold), value: fresh)
                    }
                    .padding(.top, index == .zero ? RDimension.space0 : (index == underCard ? V4Look.group : V4Look.item))
                if index == .zero, let card {
                    V4CardFace(card: card)
                        .padding(.top, V4Look.item)
                        // the card has its own arrival (Card arrival, 60 ms after its space starts to open)
                        .transition(.identity)
                        .modifier(V4Lands())
                }
            }
        }
        // S6: space opens before the card lands
        .animation(reduceMotion ? nil : RMotion.gentle, value: turn.showShown)
        // S8: the words ink in over the bleed's 560 ms
        .contentTransition(.opacity)
        .animation(reduceMotion ? nil : RMotion.standard(V4Look.wetDry), value: turn.paragraphs)
    }
}

// MARK: - The folded conversation

/// 76 A (S11, N24 "76-label A"): the conversation is one line at the end of the written piece, "how this was made ·
/// N turns", until he asks for it. A tap opens it in place: the row stays where it is, the room opens on the gentle
/// spring, the turns arrive 55 ms apart (Whoosh) and the chevron turns on the snappy spring. A new turn (his words
/// go only here, N24) washes the count for a moment. Reduce Motion: no travel; the turns fade in.
/// VoiceOver: a button, "how this was made · N turns", its value expanded or collapsed.
struct V4MadeFold<Content: View>: View {
    let turns: Int
    @Binding var open: Bool
    @ViewBuilder var content: Content

    @State private var height: CGFloat = 0
    @State private var counted: Int?
    @State private var ticked = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: RDimension.space0) {
            V4Look.strokeOuter.frame(height: RDimension.sizeBorderHairline)
            Button(action: toggle) { row }
                .rPress(small: true, haptic: RHaptic.press)
                .accessibilityLabel(V4Container.foldLabel(turns))
                .accessibilityValue(open ? "expanded" : "collapsed")
                .accessibilityHint(open ? "folds the conversation away" : "shows the conversation")
            // always laid out at its own height, so the room that opens is exactly the conversation's
            content
                .padding(.top, V4Look.item)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                .frame(height: open ? height : RDimension.space0, alignment: .top)
                .clipped()
                .allowsHitTesting(open)
                .accessibilityHidden(!open)
        }
        .task(id: turns) { await tick() }
    }

    private var row: some View {
        HStack(spacing: V4Look.pair) {
            Text("how this was made")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(V4Look.text)
            Text("· \(turns) " + (turns == 1 ? "turn" : "turns"))
                .font(V4Look.geist(12))
                .foregroundStyle(V4Look.label)
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : RMotion.snappy, value: turns)
                .background {
                    RShape.rect(V4Look.pair)
                        .fill(V4Look.reading)
                        .padding(.horizontal, -V4Look.pair)
                        .padding(.vertical, -V4Look.inside)
                        .opacity(ticked ? 1 : 0)
                }
            Spacer(minLength: V4Look.pair)
            Image(systemName: "chevron.right")
                .font(V4Look.symbol(12, .semibold))
                .foregroundStyle(V4Look.label)
                .rotationEffect(.degrees(open ? V4Look.foldTurn : 0))
                .animation(reduceMotion ? nil : RMotion.snappy, value: open)
        }
        .frame(height: V4Look.foldRow)
        .contentShape(Rectangle())
    }

    private func toggle() {
        if reduceMotion {
            open.toggle()
        } else {
            withAnimation(RMotion.gentle) { open.toggle() }
        }
    }

    /// The count's wash when a turn is added: in at once, held, then faded (S9's numbers). Not on the first draw.
    private func tick() async {
        guard let last = counted else {
            counted = turns
            return
        }
        guard turns != last else { return }
        counted = turns
        withAnimation(RMotion.standard(RNumber.motionDurationFast)) { ticked = true }
        try? await Task.sleep(for: .seconds(V4Look.washHold + RNumber.motionDurationFast))
        guard !Task.isCancelled else { return }
        withAnimation(RMotion.standard(V4Look.washFade)) { ticked = false }
    }
}
#endif
