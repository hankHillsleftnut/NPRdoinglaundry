//
//  EpisodeTiles.swift
//  V2.podcasts.a · PC-1's two tiles (Paper 02 · components part 40 FWU-0: c:episode-tile/hero/rest
//  FXR-0, c:episode-tile/square/rest FYG-0; in use on 1FSA-0 as 1FUK-0 and 1FUE-0 …). Used by PC-1
//  only, so they live in the podcasts folder (components-gap §3).
//  Hero: one raised card (radius.card, 12 between its parts, the full depth stack with the
//  ambient shadow), the episode's mesh panel (180; 132 on a short phone) with its
//  corner line in white, the 44 lit play on the panel's seam 16 from the trailing edge, then the
//  inky title (2xl, 48 kept clear for the play) and one plain line.
//  F343 (founder, 16 Nov: "the card that's up top has like a weird gray thing on it on the sides, like its
//  border on the sides for some reason is a little weird"): Paper's 8 of card showed round the panel as a thin
//  frame, grey in dark. The hero's panel now runs to the card's own edge at the top and both sides, wearing the
//  card's top corners, with nothing between the picture and the edge; its foot is a straight seam the play sits
//  on. The label, the title and the play are where they were.
//  Square: the same card without the ambient shadow, its square mesh edge to edge as the hero's (F343), 8 between
//  it and the words, 4 between the inky title (base, two lines at most) and the date line.
//
import SwiftUI

extension RTextStyle {
    /// The hero's title (Paper 1FUO-0: display-inky, --text-2xl, ink card, tracking card, leading tight).
    static let episodeHeroTitle = RTextStyle(
        family: .inky(axis: -10),
        size: RDimension.fontSize2xl,
        weight: .regular,
        tracking: RNumber.fontTrackingCard,
        leading: RTextStyle.inkCard.leading,
        relativeTo: .title
    )
    /// A square's title (Paper 1FUH-0: display-inky, --text-base, ink card, tracking card, leading tight).
    static let episodeTileTitle = RTextStyle(
        family: .inky(axis: -10),
        size: RDimension.fontSizeBase,
        weight: .regular,
        tracking: RNumber.fontTrackingCard,
        leading: RTextStyle.inkCard.leading,
        relativeTo: .headline
    )
}

extension EpisodeArt {
    var recipe: RArtworkRecipe {
        switch self {
        // Paper 1FUP-0's dark brown to amber (QA batch 6); the shared `weekly` renders a lighter wash (PCD-15)
        case .weekly: RArtworkRecipes.weeklyLibrary
        case .brief: RArtworkRecipes.brief
        case .first: RArtworkRecipes.first
        case .calls: RArtworkRecipes.calls
        }
    }
}

/// The mesh filling whatever frame it's given: a brief's own art when it has one (F104), else its kind's.
private struct EpisodeArtwork: View {
    let art: EpisodeArt
    var briefArt: BriefArt?
    /// The panel's own corners; 0 where the card clips it (the hero, F343).
    var cornerRadius: CGFloat = RDimension.radiusPanel

    var body: some View {
        GeometryReader { proxy in
            RArtwork(
                recipe: briefArt?.recipe ?? art.recipe,
                width: proxy.size.width, height: proxy.size.height, cornerRadius: cornerRadius
            )
        }
        .accessibilityHidden(true)
    }
}

struct EpisodeHeroTile: View {
    let hero: EpisodeHero
    /// Opens the episode's player (PC.live.player); nil keeps the tile as drawn and inert, the play "not available yet".
    var open: (() -> Void)?

    @Environment(\.rCompactHeight) private var compactHeight
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Paper 1FUP-0: 180; on a short phone the brief card's panel height, so the squares stay in view.
    static let panelHeight: CGFloat = 180 // literal-ok: Paper 1FUP-0

    private var panelHeight: CGFloat {
        compactHeight ? RBriefCard.panelHeight : Self.panelHeight
    }

    private var accessibilitySize: Bool {
        dynamicTypeSize.isAccessibilitySize
    }

    var body: some View {
        if let open {
            Button(action: open) { card }
                .rPress(haptic: RHaptic.press)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
                .accessibilityHint("opens the player")
                .accessibilityIdentifier("podcasts.hero")
        } else {
            card
        }
    }

    /// F343: the room the card keeps round its words (Paper's card padding); the panel has none.
    static let inset = RDimension.space2

    private var card: some View {
        VStack(alignment: .leading, spacing: RDimension.space0) {
            // the card's words are one element; the play stays its own, so VoiceOver reaches it
            // and hears that it isn't available yet
            VStack(alignment: .leading, spacing: RDimension.space3) {
                // the panel's room; the picture itself is drawn over the card's edge below (F343)
                Color.clear.frame(height: panelHeight)
                words.padding(.horizontal, Self.inset)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(spoken)
            .accessibilityIdentifier("podcasts.hero")
            if accessibilitySize {
                // at accessibility sizes the play moves under the words, as the brief card's does
                EpisodePlayPlaceholder(available: open != nil)
                    .padding(.leading, RDimension.space2 + Self.inset)
                    .padding(.vertical, RDimension.space2)
            }
        }
        .padding(.bottom, Self.inset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .rRaised(RDimension.radiusCard)
        // F343: over the card's inner strokes, so no line or band of card shows between the picture and the edge
        .overlay(alignment: .top) { panel }
        .overlay(alignment: .topTrailing) {
            // on the seam: half of it hangs below the panel (Paper 1FUQ-0: bottom −22, right 16)
            if !accessibilitySize {
                EpisodePlayPlaceholder(available: open != nil)
                    .padding(.trailing, RDimension.space2 + RDimension.space4)
                    .offset(y: panelHeight - RDimension.sizeControlDefault / 2)
            }
        }
    }

    private var spoken: String {
        [hero.title, hero.label.replacingOccurrences(of: " · ", with: ", "), hero.subline]
            .compactMap(\.self)
            .joined(separator: ", ")
    }

    /// The picture, edge to edge under the card's top corners, its label where Paper draws it.
    private var panel: some View {
        EpisodeArtwork(art: hero.art, briefArt: hero.briefArt, cornerRadius: RDimension.space0)
            .frame(height: panelHeight)
            .overlay(alignment: .topLeading) {
                Text(hero.label)
                    .rText(.briefLabel)
                    .foregroundStyle(RColor.glowPrimaryForeground)
                    .padding(.leading, RDimension.space4 + Self.inset)
                    .padding(.top, RDimension.space3 + Self.inset)
            }
            .clipShape(RShape.top(RDimension.radiusCard))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: RDimension.space1) {
            Text(hero.title)
                .rText(.episodeHeroTitle)
                .foregroundStyle(RColor.textPrimary)
                .rBalancedLines()
                .fixedSize(horizontal: false, vertical: true)
                // 48 clear on the trailing side so the title never runs under the play (Paper 1FUN-0)
                .padding(.trailing, accessibilitySize ? RDimension.space0 : RDimension.space12)
            if let subline = hero.subline {
                Text(subline)
                    .rText(.textMd)
                    .foregroundStyle(RColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(RDimension.space2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The hero's 44 lit play (Paper c:button/lit/play 1FUR-0), drawn ahead of the player and the shared
/// lit play button (V2.playbutton, after #201): the lit face from the design system's `rLit`, not a
/// button, and VoiceOver says it isn't available yet. V2.podcasts.d swaps it for the shared button.
struct EpisodePlayPlaceholder: View {
    /// With a player behind the tile, the tile is the button and this is only its face.
    var available = false

    var body: some View {
        RSymbol(name: "play.fill", size: .regular, tint: RColor.glowPrimaryForeground, glyphScale: RSymbol.playGlyphScale)
            .frame(width: RDimension.sizeControlDefault, height: RDimension.sizeControlDefault)
            .background { Color.clear.rLit(RDimension.radiusControl) }
            .accessibilityElement()
            .accessibilityLabel("play")
            .accessibilityValue(available ? "" : PodcastsModel.notAvailableYet)
            .accessibilityHidden(available)
            .accessibilityIdentifier("podcasts.hero.play")
    }
}

struct EpisodeSquareTile: View {
    let square: EpisodeSquare
    /// Opens the episode's player (PC.live.player); nil keeps the square a plain card.
    var open: (() -> Void)?

    var body: some View {
        if let open {
            Button(action: open) { card }
                .rPress(haptic: RHaptic.press)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
                .accessibilityHint("opens the player")
                .accessibilityIdentifier("podcasts.square.\(square.id)")
        } else {
            card
                .accessibilityElement(children: .combine)
                .accessibilityLabel(spoken)
                .accessibilityIdentifier("podcasts.square.\(square.id)")
        }
    }

    private var spoken: String {
        "\(square.title), \(square.meta.replacingOccurrences(of: " · ", with: ", "))"
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: RDimension.space2) {
            // F343: the picture's room; the picture itself is drawn over the card's edge below, as the hero's is
            Color.clear.aspectRatio(1, contentMode: .fit)
            VStack(alignment: .leading, spacing: RDimension.space1) {
                Text(square.title)
                    .rText(.episodeTileTitle)
                    .foregroundStyle(RColor.textPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(square.meta)
                    .rText(.metaLine)
                    .foregroundStyle(RColor.textLabel)
            }
            .padding(.horizontal, RDimension.space1 + RDimension.space2)
            .padding(.top, RDimension.space1)
            .padding(.bottom, RDimension.space2)
        }
        .padding(.bottom, RDimension.space2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .rRaised(RDimension.radiusCard)
        // F343: edge to edge at the top and sides, under the card's top corners, over its inner strokes
        .overlay(alignment: .top) {
            EpisodeArtwork(art: square.art, briefArt: square.briefArt, cornerRadius: RDimension.space0)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RShape.top(RDimension.radiusCard))
                .allowsHitTesting(false)
        }
    }
}
