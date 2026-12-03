//
//  REmptyLine.swift
//  M14 C39.2: the empty state (design-system/components/loading-and-empty.md, reference §C39;
//  Paper G7O-0, the drawer's "nothing yet" and "no results", and M3's E4L-0). Never a blank
//  screen. Two looks. `.mark` (offline, no results, a failure's line): a 52 raised mark
//  (rEmptyMark) with a 24 glyph in icon.muted, 12 above an SF 17 line in text.secondary
//  (tracking.card) that says what will be here, and an SF 14 text.tertiary line under it
//  (gap 4) that says how it fills. `.orb` (F537, a page that hasn't filled yet: journal,
//  drawer, podcasts, goals, you): the paper orb (REmptyOrb) 32 above the line as an inky
//  title, the plain line 8 under it. Both centred, padded 40 / 16, wrapping without a
//  one-word last line, with at most one action as a text button. It arrives with the appear
//  stagger (mark or orb, line, subline) and then stays still. A page whose empty state is
//  all it shows hosts it in REmptyPageScroll, so every page centres it on the same line.
//
import SwiftUI

struct REmptyLine: View {
    /// One thing the person can do from here, as a plain text button; usually none.
    struct Action {
        let title: String
        let perform: () -> Void
    }

    /// What will be here ("nothing yet. say anything.").
    let line: String
    /// How it fills ("what you say shows up here, by day"); nil for a one-line state.
    var subline: String?
    /// The glyph in the raised mark (an SF Symbol name); nil shows no mark, only the words.
    var symbol: String?
    var action: Action?
    /// F537 (founder, 2 Dec, on the A2 mock: "white with ring is good"): `.orb` draws the privacy orb's shape in
    /// raised paper (REmptyOrb) with the line as an inky title, for a page that is empty because it hasn't filled
    /// yet (journal, podcasts, goals, you). `.mark` is the small raised mark for everything else.
    var look: Look = .mark
    /// What the orb's ring sits on, so its lip matches the page (the drawer is a subtle surface).
    var surface: Color = RColor.backgroundCanvas

    enum Look {
        case mark, orb
    }

    /// What VoiceOver reads: the line, then the subline, as one sentence.
    static func spoken(line: String, subline: String?) -> String {
        subline.map { "\(line) \($0)" } ?? line
    }

    var body: some View {
        switch look {
        case .mark: markBody
        case .orb: orbBody
        }
    }

    /// F537: the paper orb, then the inky title and the plain line under it. It arrives with the appear stagger
    /// and then stays still.
    private var orbBody: some View {
        VStack(spacing: RDimension.space0) {
            if let symbol {
                REmptyOrb(symbol: symbol, surface: surface)
                    .padding(.bottom, RDimension.space8)
                    .rAppear(index: 0)
                    .accessibilityHidden(true)
            }
            Text(line)
                .rText(.inkCard)
                .foregroundStyle(RColor.textPrimary)
                .rBalancedLines()
                .rAppear(index: 1)
            if let subline {
                Text(subline)
                    .rText(.body)
                    .foregroundStyle(RColor.textSecondary)
                    .rBalancedLines()
                    .padding(.top, RDimension.space2)
                    .rAppear(index: 2)
            }
            if let action {
                RButton(title: action.title, variant: .text, action: action.perform)
                    .padding(.top, RDimension.space3)
                    .rAppear(index: 3)
                    .accessibilityIdentifier("empty.action")
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: RDimension.layoutReadingWidth)
        .padding(.vertical, RDimension.space10)
        .padding(.horizontal, RDimension.space4)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Self.spoken(line: line, subline: subline))
    }

    private var markBody: some View {
        VStack(spacing: RDimension.space1) {
            if let symbol {
                // an empty mark arrives once with its page (the sun rises over "couldn't load")
                RSymbol(name: symbol, size: .large, tint: RColor.iconMuted, arrives: true)
                    .frame(width: RDimension.sizeEmptyMark, height: RDimension.sizeEmptyMark)
                    .rEmptyMark()
                    .padding(.bottom, RDimension.space3 - RDimension.space1)
                    .rAppear(index: 0)
                    .accessibilityHidden(true)
            }
            Text(line)
                .rText(.bodyReading)
                .foregroundStyle(RColor.textSecondary)
                .rAppear(index: 1)
            if let subline {
                Text(subline)
                    .rText(.textMd)
                    .foregroundStyle(RColor.textTertiary)
                    .rAppear(index: 2)
            }
            if let action {
                RButton(title: action.title, variant: .text, action: action.perform)
                    .padding(.top, RDimension.space2)
                    .rAppear(index: 3)
                    .accessibilityIdentifier("empty.action")
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, RDimension.space10)
        .padding(.horizontal, RDimension.space4)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Self.spoken(line: line, subline: subline))
    }
}

/// F537 (founder, 2 Dec, "white with ring is good", picked from plans/empty-states-2dec A2): the privacy orb
/// (PrivacyOrb: 128 ring, 76 disc) at 0.8, made of paper instead of light. A soft pool under it, a hairline ring
/// with a lip cast below, and the raised paper disc holding the ink glyph in ink.default. Nothing is lit, so the
/// page's blue stays for its real action. F356: no bright line at the top of either circle; the lit edge is the
/// faint inner stroke all the way round, the same in light and dark.
struct REmptyOrb: View {
    let symbol: String
    var surface: Color = RColor.backgroundCanvas

    private static let pool: CGFloat = 141 // literal-ok: the privacy orb's 176 wash at 0.8
    private static let ring: CGFloat = 102 // literal-ok: its 128 ring at 0.8
    private static let disc: CGFloat = 61 // literal-ok: its 76 disc at 0.8
    /// The lip under the ring. A2's CSS is `0 8 24 -8`; SwiftUI has no spread, so the radius and this strength
    /// were matched by eye against the mock, not converted from it.
    private static let lipOpacity = RNumber.opacityDimmed * 2

    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [RColor.depthShadowAmbient, .clear], center: .center, startRadius: 0, endRadius: Self.pool / 2))
                .frame(width: Self.pool, height: Self.pool)
            Circle()
                .fill(surface)
                .shadow(color: RColor.depthShadowCast.opacity(Self.lipOpacity), radius: 8, y: 8) // literal-ok: the A2 lip, by eye
                // one hairline: the ring is a line on the page, not a raised edge (the disc keeps the pair)
                .overlay(Circle().strokeBorder(RColor.borderSubtle, lineWidth: RDimension.sizeBorderHairline))
                .frame(width: Self.ring, height: Self.ring)
            Circle()
                .fill(RColor.backgroundRaised)
                .overlay(Circle().strokeBorder(RColor.depthStrokeInner, lineWidth: RDimension.sizeBorderHairline))
                .overlay(Circle().stroke(RColor.depthStrokeOuter, lineWidth: RDimension.sizeBorderHairline))
                .shadow(color: RColor.depthShadowContact, radius: 1, y: 1)
                .shadow(color: RColor.depthShadowCast, radius: 5, y: 8)
                .frame(width: Self.disc, height: Self.disc)
            RSymbol(name: symbol, size: .large, tint: RColor.inkDefault)
        }
        .frame(width: Self.ring, height: Self.ring)
        .accessibilityHidden(true)
    }
}

/// G.empty-centred (change 27, F91; Paper "6 · Settings", frame 3): where a page's empty state sits. When the empty
/// line is all a page has to say, it sits dead centre in what the page shows, on every page, the same way: it takes
/// the height of the scroll view it's in (or the page, outside one), less the padding the page puts around it
/// (`around`, so nothing scrolls by those few points), and centres in it. `when` keeps it in the flow when the page
/// also shows content under it (an offline line over kept content). One rule, so no page floats its own.
private struct REmptyPagePlacement: ViewModifier {
    let around: CGFloat
    let when: Bool

    func body(content: Content) -> some View {
        if when {
            // The page's height is a floor, not a fixed frame: words taller than the page (landscape, large text)
            // grow the stack and scroll, instead of spilling out above it where no scroll reaches.
            ZStack {
                Color.clear
                    .containerRelativeFrame(.vertical, alignment: .center) { length, _ in
                        max(length - around, RDimension.space0)
                    }
                content
            }
            .frame(maxWidth: .infinity)
        } else {
            content
        }
    }
}

extension View {
    /// A page's empty state (REmptyLine, with its pill when it has one), centred in the page (change 27, F91).
    /// `around`: the vertical padding the page adds around it inside its scroll view.
    func rEmptyPage(around: CGFloat = RDimension.space0, when: Bool = true) -> some View {
        modifier(REmptyPagePlacement(around: around, when: when))
    }
}

/// The padding a page puts above and below its column inside its scroll view: the same on every tab page, so
/// `rEmptyPage(around:)` lands every empty state on one centre line (alignment pass J9: goals sat 53 above podcasts).
/// The top is the one resting line under every bar (F556, `REdgeAnchor.firstRowRest`), so a page that is only an empty
/// state starts where a page with content does.
enum REmptyPageInsets {
    static let top = REdgeAnchor.firstRowRest
    static let bottom = RDimension.space8
    static let around = top + bottom
}

/// A page whose empty state is all it shows (podcasts, the "you" placeholder): the page's scroll, margins and
/// `rEmptyPage`, exactly as a page that also has content lays it out (GoalsReadPage), so both centre on the same
/// line. Being a scroll, words taller than the page (accessibility sizes on a small phone) scroll instead of
/// running under the bar or the tabs.
struct REmptyPageScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            content()
                .rEmptyPage(around: REmptyPageInsets.around)
                .padding(.horizontal, RDimension.spaceScreenMargin)
                .padding(.top, REmptyPageInsets.top)
                .padding(.bottom, REmptyPageInsets.bottom)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
    }
}

#if DEBUG
/// Lab page "empty": the drawer's first day, search with no results, a one-line state, and one
/// with an action. `-DesignLabAutoplay` re-inserts the first so the stagger can be recorded.
struct REmptyLineGallery: View {
    @State private var shown = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDimension.space6) {
                caption("drawer · nothing yet (G7O-0)")
                VStack {
                    if shown {
                        REmptyLine(line: "nothing yet. say anything.", subline: "what you say shows up here, by day", symbol: "bubble.left")
                    }
                }
                .frame(maxWidth: .infinity, minHeight: RDimension.sizeIllustration)
                .rWash(RDimension.radiusPanel)
                RPill(title: "again", style: .raised) {
                    shown = false
                    Task {
                        try? await Task.sleep(for: .seconds(RNumber.motionDurationFast))
                        shown = true
                    }
                }
                caption("a page not filled yet · the paper orb (F537, A2)")
                REmptyLine(
                    line: "your episodes bring together what you've shared.",
                    subline: "they appear here as you write or talk about your days.",
                    symbol: RTab.podcasts.symbol,
                    look: .orb
                )
                caption("search · no results")
                REmptyLine(line: "nothing with that word yet", subline: "try another word you might have said", symbol: "magnifyingglass")
                    .rWash(RDimension.radiusPanel)
                caption("one line, no mark")
                REmptyLine(line: "nothing much moved. enjoy the quiet.")
                    .rWash(RDimension.radiusPanel)
                caption("with one action")
                REmptyLine(
                    line: "no goals yet.",
                    subline: "say what you're working toward, or wait and i'll notice.",
                    symbol: "flag",
                    action: .init(title: "say one now") {}
                )
                .rWash(RDimension.radiusPanel)
            }
            .padding(RDimension.spaceScreenMargin)
        }
        .task {
            guard ProcessInfo.processInfo.arguments.contains("-DesignLabAutoplay") else { return }
            for _ in 0 ..< 2 {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                shown = false
                do { try await Task.sleep(for: .seconds(RNumber.motionDurationFast)) } catch { return }
                shown = true
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).rText(.label).foregroundStyle(RColor.textLabel)
    }
}

#Preview("empty line") { REmptyLineGallery() }
#endif
