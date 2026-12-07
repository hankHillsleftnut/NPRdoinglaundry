//
//  V4Look.swift
//  Retro Demo (DEBUG only): voice journal v4's look, from the prototype (proto/s1-base.js, s2-parts.js):
//  the geometry, the three families (Exposure ink titles, Hedvig reading text, Geist labels), the stand-in
//  pictures (rendered once from the prototype's own scenes: blur, gradient, vignette, grain), the white print frame,
//  the colour wash under a picture, and the bar's five bars. The colours are the prototype's token values.
//
#if DEBUG
import SwiftUI
import UIKit

enum V4Look {
    // geometry (W 393): the gutter, tiles, the first-row line and the spacing levels
    static let gutter: CGFloat = 24
    static let gap: CGFloat = 12
    static let tileHeight: CGFloat = 196
    static let tileHero: CGFloat = 118
    static let tileRadius: CGFloat = 20
    /// The words' inset inside a tile (the prototype's 16: fanSpec and the title both start on it).
    static let tileInset: CGFloat = 16
    static let panelRadius: CGFloat = 12
    static let readyHeight: CGFloat = 180
    /// The ready card's picture panel (the prototype's 180 card less its 85 of words).
    static let readyPicture: CGFloat = 95
    static let pageTop: CGFloat = 126
    static let pageHero: CGFloat = 216
    static let inside: CGFloat = 4
    static let pair: CGFloat = 8
    static let item: CGFloat = 12
    static let group: CGFloat = 24
    static let section: CGFloat = 40
    static let barHeight: CGFloat = 56
    /// N10: a labelled action's height, a step under the bar's 56 so it never reads as a second bar (D).
    static let chipHeight: CGFloat = 40
    /// N10: where the foot's fade turns solid, as a share of its height: above the bar's top in every new foot (D).
    static let footSolid: CGFloat = 0.4
    /// N10 "chips": solid by the chips' top edge too (the rest fade is 210 tall; the chips' top is ~150 up) (D).
    static let footSolidChips: CGFloat = 0.22
    /// The bars' corner: half their height, a pill.
    static let barRadius: CGFloat = 28
    /// The optical step (2): a line set just under the one above it.
    static let optical: CGFloat = 2
    // the bar's parts (barV3, F649; T1 A). O: the prototype's values
    /// The words' inset from the pill's rounded end.
    static let fieldInset: CGFloat = 18
    /// The send / mic well inside the 56 pill: 40, so its 20 radius plus the 8 inset is the pill's 28 (concentric).
    static let sendWell: CGFloat = 40
    /// How far the listening glow spreads past the pill.
    static let glowBleed = CGSize(width: 30, height: 34)
    /// The glow comes and goes over half a second (barV3).
    static let glowFade = 0.5
    /// S3 A: the settled glow is an ember, lower but never out ("light is kept for actions", F537). It breathes
    /// between these on a 2.2 s half cycle (`RMotion.dreamBreath`'s length); Reduce Motion holds it at the top.
    static let emberHigh = 0.45
    static let emberLow = 0.31
    static let emberBreath = 2.2
    /// N11 B: the heat row's width in the pill: eight squares of 8 with gaps of 4 (two and a half seconds of voice).
    static let heatRowWidth = RDimension.space16 + RDimension.space8 - RDimension.space1
    /// T1 A: the field comes in 50 ms after the voice words start to leave, so the two are never both at full.
    static let fieldLag = 0.05
    /// N23 `host`: the field (UIKit's own, which takes its new place at once) comes in once the bar has landed.
    static let fieldLagRiding = 0.24
    /// The grid's foot: the page fades to the canvas over the last 110 above the bar, and the bar rests 16 above the tabs.
    static let gridFootFade: CGFloat = 110
    static let barLift: CGFloat = 16
    /// A label's line ("earlier"): 18 tall, its words on the bottom.
    static let labelLine: CGFloat = 18
    /// The ready card's "new" dot.
    static let newDotSize: CGFloat = 7
    /// The ready card's play well.
    static let playWell: CGFloat = 44
    /// A print in a tile's fan: 56 × 70, corner 4, a 5 paper frame (fanSpec), and its warm shadow.
    static let printSize = CGSize(width: 56, height: 70)
    static let printRadius: CGFloat = 4
    static let printFrame: CGFloat = 5
    static var printShadow: Color { Color(red: 40 / 255, green: 30 / 255, blue: 20 / 255).opacity(0.24) } // literal-ok: the demo's palette, the prototype's token value
    /// The darkening at a picture's top and bottom, so white words on it read.
    static let scrim = Color.black
    // the session page (proto s2-parts). O: the prototype's values
    /// Room under the thread's end, so its last line clears the bar.
    static let threadEnd: CGFloat = 220
    /// The paper's fade under the bar: shorter while a session runs (the bar alone), taller with the carry-on row.
    static let footFadeLive: CGFloat = 150
    static let footFadeRest: CGFloat = 210
    /// The page top's fade behind the grid and more buttons.
    static let topFade: CGFloat = 124
    /// The page's top buttons.
    static let topWell: CGFloat = 36
    /// The carry-on row's small well.
    static let miniWell: CGFloat = 32
    /// A chapter's marker print, top right, and the room its heading leaves for it.
    static let marker: CGFloat = 40
    static let markerRoom: CGFloat = 52
    /// Reading measures: the lede, and his bubble (its text measure is what S4's page writes to).
    static let ledeMeasure: CGFloat = 267
    static let bubbleMeasure: CGFloat = 286
    static let bubbleRadius: CGFloat = 20
    /// A figure: the picture panel, a thumb, the print card's corner.
    static let figurePanel: CGFloat = 200
    static let figureThumb: CGFloat = 72
    static let figureRadius: CGFloat = 10
    /// The page follows the voice over 0.6 s and the thread's end over 0.5 s; a new line arrives over 0.4 s.
    static let readFollow = 0.6
    static let threadFollow = 0.5
    static let lineArrive = 0.4
    /// F507: Retro's words bleed and dry over 560 ms.
    static let wetDry = 0.56
    /// A playing clip drifts inside a 6% larger frame.
    static let clipDrift: CGFloat = 1.06
    static let clipRest: CGFloat = 1
    /// The colour wash under a picture runs 430 down the page.
    static let washHeight: CGFloat = 430
    /// The clip badge: 24 tall, 7 before the play glyph, 9 after the length.
    static let badgeHeight: CGFloat = 24
    static let badgeLead: CGFloat = 7
    static let badgeTrail: CGFloat = 9
    /// The pill's five bars: 3 wide, 2.5 apart, in a 22 box.
    static let barsWidth: CGFloat = 3
    static let barsGap: CGFloat = 2.5
    static let barsHeight: CGFloat = 22
    /// The stop square: 14, corner 3.
    static let stopGlyph: CGFloat = 14
    static let stopGlyphRadius: CGFloat = 3

    // S4 A (N7.2, "For the first one, we can do A. Like the new journal thing."): the new journal opens blank, and
    // what he writes lands on the page and inks in. batch3-7dec/S4/NOTES §4; D designed, O ours, M measured.
    /// Rule 7: his words start on the page's first line, 118 down (D).
    static let freshTop: CGFloat = 118
    /// Rule 7: his words keep the bubble's text measure (286 less its 16 each side), so the gather never rewraps (O).
    static let wordsMeasure: CGFloat = bubbleMeasure - 2 * tileInset
    // N9 (7 Dec, "They need to be skeuomorphic"): the physical card's convex face (D).
    /// The top light fades out by 45% of the card's height.
    static let faceLight: CGFloat = 0.45
    /// The foot's shade starts at 60% and deepens to the sunken shade at the foot.
    static let faceShade: CGFloat = 0.6
    /// SF 17 on a 23 line: one line down, where the invitation steps on focus (rule 3, D).
    static let wordsLine: CGFloat = 23
    /// Rule 2: the invitation's ink, the page's text at 0.30 (light) / 0.32 (dark) (D).
    static let inviteLight = 0.30
    static let inviteDark = 0.32
    /// Rule 2: in over 350 ms, rising 6, 80 ms after the page lands (D; the rise is round 2's whoosh).
    static let inviteIn = 0.35
    static let inviteRise: CGFloat = 6
    static let inviteAfter = 0.08
    /// Round 2 B: the page lands listening at +423 ms after the tap (O, measured in round 2's film).
    static let pageLands = 0.42
    /// Rule 3: on focus the invitation drops to 0.6 of itself over 200 ms (D).
    static let inviteFocus = 0.6
    /// Rule 4: out over 200 ms, drifting 6 down (D).
    static let inviteOut = 0.2
    /// Rule 6: back after 1.2 s with nothing on the page, over 400 ms (D).
    static let inviteBack = 1.2
    static let inviteBackFade = 0.4
    /// Rule 9: a letter in an unfinished word: the text at 0.55 (D).
    static let wet = 0.55
    /// Rule 10: a word is finished on a space, punctuation, or a 450 ms pause; it goes 0.55 → 1 over 200 ms (D).
    static let wordPause = 0.45
    static let inkRise = 0.2
    /// Rule 11: a block (paste, dictation) inks word by word, 40 ms apart (D).
    static let inkStep = 0.04
    /// Rule 16: the wash forms round his words in 140 ms, then the bubble goes to the right edge (O, F506).
    static let gatherWash = RNumber.motionDurationFast
    /// The caret: 2 wide, blinking once a second after half a second idle (system caret, D).
    static let caretWidth: CGFloat = 2
    static let caretBlink = 0.5
    /// Rule 21: a blank tile folds to 0.92 over 200 ms when nothing was said (D).
    static let foldScale: CGFloat = 0.92
    static let foldTime = 0.2
    /// Round 2 B: the page grows out of the new tile 60 ms after it's born (O).
    static let bornLead = 0.06

    // the prototype's colours (RColor light / dark)
    static let paper = Color(red: 0.992, green: 0.988, blue: 0.980) // literal-ok: the demo's palette, the prototype's token value #FDFCFA
    static let printInk = Color(red: 0.106, green: 0.102, blue: 0.094) // literal-ok: the demo's palette, the prototype's token value #1B1A18
    static let printLabel = Color(red: 0.435, green: 0.424, blue: 0.404) // literal-ok: the demo's palette, the prototype's token value #6F6C67
    static let newDot = Color(red: 0.498, green: 0.804, blue: 1) // literal-ok: the demo's palette, the prototype's token value #7FCDFF
    static let sky = Color(red: 0.263, green: 0.718, blue: 1) // literal-ok: the demo's palette, the prototype's token value #43B7FF
    static let amber = Color(red: 0.906, green: 0.647, blue: 0.118) // literal-ok: the demo's palette, the prototype's token value #E7A51E

    static var canvas: Color { RColor.backgroundCanvas }
    static var raised: Color { RColor.backgroundRaised }
    static var underlay: Color { RColor.backgroundUnderlay }
    static var text: Color { RColor.textPrimary }
    static var label: Color { RColor.textLabel }
    static var accent: Color { RColor.accentDefault }
    /// The wash on the sentence being read (#E3F2FD light).
    static var reading: Color { Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.184, green: 0.659, blue: 0.941, alpha: 0.16) : UIColor(red: 0.890, green: 0.949, blue: 0.992, alpha: 1) }) } // literal-ok: the demo's palette, the prototype's token value
    static var waveIdle: Color { Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.306, green: 0.294, blue: 0.275, alpha: 1) : UIColor(red: 0.776, green: 0.761, blue: 0.745, alpha: 1) }) } // literal-ok: the demo's palette, the prototype's token value
    static var strokeOuter: Color { Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.07) : UIColor(red: 0.157, green: 0.141, blue: 0.118, alpha: 0.10) }) } // literal-ok: the demo's palette, the prototype's token value
    static var cast: Color { Color(red: 0.275, green: 0.204, blue: 0.118).opacity(0.16) } // literal-ok: the demo's palette, the prototype's token value
    static var contact: Color { Color(red: 0.227, green: 0.173, blue: 0.110).opacity(0.10) } // literal-ok: the demo's palette, the prototype's token value

    // MARK: Type

    // E2 (7 Dec audit): every family scales with Dynamic Type from the design's size at the default setting,
    // so the demo's words grow with his text size instead of staying fixed.

    static func ink(_ size: CGFloat) -> Font {
        .custom(ExposureFont.postScriptName(axis: -20, italic: false), size: size, relativeTo: .body)
    }

    static func serif(_ size: CGFloat) -> Font {
        RFamily.display(opticalSize: min(24, max(12, size)), size: size).map { Font(UIFontMetrics(forTextStyle: .body).scaledFont(for: $0)) }
            ?? .custom(RFamily.display, size: size, relativeTo: .body)
    }

    static func geist(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom(RFamily.label(weight), size: size, relativeTo: .body)
    }

    /// An SF Symbol's size, scaled with Dynamic Type like the words beside it.
    static func symbol(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: UIFontMetrics(forTextStyle: .body).scaledValue(for: size), weight: weight)
    }

    /// Extra space between lines so a font sits on the design's line height.
    static func spacing(_ font: UIFont?, lineHeight: CGFloat) -> CGFloat {
        max(0, lineHeight - (font?.lineHeight ?? lineHeight))
    }

    static func serifSpacing(_ size: CGFloat, _ lineHeight: CGFloat) -> CGFloat {
        spacing(RFamily.display(opticalSize: min(24, max(12, size)), size: size), lineHeight: lineHeight)
    }

    static func inkSpacing(_ size: CGFloat, _ lineHeight: CGFloat) -> CGFloat {
        spacing(UIFont(name: ExposureFont.postScriptName(axis: -20, italic: false), size: size), lineHeight: lineHeight)
    }

    static func tint(_ scene: V4Scene) -> (Color, Color) {
        switch scene {
        case .dusk: (Color(red: 208 / 255, green: 112 / 255, blue: 95 / 255), Color(red: 95 / 255, green: 83 / 255, blue: 132 / 255)) // literal-ok: the demo's palette, the prototype's token value
        case .path: (Color(red: 169 / 255, green: 195 / 255, blue: 137 / 255), Color(red: 234 / 255, green: 223 / 255, blue: 194 / 255)) // literal-ok: the demo's palette, the prototype's token value
        case .desk: (Color(red: 234 / 255, green: 223 / 255, blue: 207 / 255), Color(red: 255 / 255, green: 223 / 255, blue: 160 / 255)) // literal-ok: the demo's palette, the prototype's token value
        case .sea: (Color(red: 60 / 255, green: 134 / 255, blue: 191 / 255), Color(red: 241 / 255, green: 230 / 255, blue: 214 / 255)) // literal-ok: the demo's palette, the prototype's token value
        case .table: (Color(red: 138 / 255, green: 94 / 255, blue: 61 / 255), Color(red: 239 / 255, green: 231 / 255, blue: 218 / 255)) // literal-ok: the demo's palette, the prototype's token value
        case .road: (Color(red: 156 / 255, green: 200 / 255, blue: 238 / 255), Color(red: 126 / 255, green: 156 / 255, blue: 119 / 255)) // literal-ok: the demo's palette, the prototype's token value
        }
    }

    static func art(_ name: String) -> RArtworkRecipe {
        switch name {
        case "evening": RArtworkRecipes.evening
        case "morning": RArtworkRecipes.morning
        case "quiet": RArtworkRecipes.quiet
        case "weekly": RArtworkRecipes.weekly
        case "brief": RArtworkRecipes.brief
        case "first": RArtworkRecipes.first
        case "weeklyLibrary": RArtworkRecipes.weeklyLibrary
        default: RArtworkRecipes.calls
        }
    }
}

/// The tiles' surface (7 Dec, N8: "The sessions page UI has like a weird treatment for the cards. Fix that.").
/// They were `rRaised`: the grab-height recipe (level 2) with the old shadows that climb above the top edge and a wide
/// ambient layer, so a grid of them read as pillows in a grey haze. surfaces.md puts cards you open at level 1.
/// Three looks to compare, chosen only by `-DemoTileLook card|page|wash` (default card):
/// - card: level 1, the box-shadow look: top light, inner ring, outer hairline, contact and the card cast pulled in by its spread
/// - page: no surface; the prints and words sit on the page (wash before raise, content lives on the page)
/// - wash: level 0.5, the warm tint, no shadow, no stroke
/// - skeu (7 Dec, N9: "They need to be skeuomorphic"): the default. A physical card: a convex face (lit at the top,
///   shaded toward the bottom), the composer's stack (top light, inner ring, outer hairline, contact, cast and ambient
///   pulled in by their spreads, so no haze) and a bevel at the foot, so it reads as a thing with a thickness.
enum V4TileLook: String {
    case skeu, card, page, wash

    static let current: V4TileLook = {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-DemoTileLook"), index + 1 < args.count else { return .skeu }
        return V4TileLook(rawValue: args[index + 1]) ?? .skeu
    }()

    /// The physical card's stack: the composer at rest, plus the foot's bevel (inset 0 −1 0, the sunken shade).
    static let skeuStack: [RShadowLayer] = RElevation.boxShadowComposerRest + [
        RShadowLayer(color: RColor.depthShadowSunken, x: RDimension.space0, y: -RDimension.sizeBorderHairline * 2, blur: RDimension.space0, spread: RDimension.space0, inset: true),
    ]

    /// The convex face: the top light fades out by the middle, the sunken shade comes in toward the foot.
    static let skeuFace = LinearGradient(
        stops: [
            .init(color: RColor.depthStrokeInner, location: 0),
            .init(color: RColor.depthStrokeInner.opacity(0), location: V4Look.faceLight),
            .init(color: RColor.depthShadowSunken.opacity(0), location: V4Look.faceShade),
            .init(color: RColor.depthShadowSunken, location: 1),
        ],
        startPoint: .top, endPoint: .bottom
    )

    /// The card stack: the three strokes over the level-1 shadows (all existing tokens).
    static let cardStack: [RShadowLayer] = RElevation.boxShadowStrokeInnerTop + RElevation.boxShadowStrokeInner
        + RElevation.boxShadowStrokeOuter + RElevation.tierCard

    /// The words start on the card's inset, or on the page's gutter line when there is no card.
    var inset: CGFloat { self == .page ? 0 : V4Look.tileInset }
}

extension View {
    /// An earlier session's tile, in the chosen look.
    @ViewBuilder func v4TileSurface(_ radius: CGFloat = V4Look.tileRadius) -> some View {
        switch V4TileLook.current {
        case .skeu:
            // N21: the app's own raised card (the podcast tiles, goal card, answer card), not N9's own gradient face
            rRaised(radius)
        case .card:
            background(RColor.backgroundRaised, in: RShape.rect(radius))
                .rBoxShadows(V4TileLook.cardStack, radius: radius)
        case .page:
            contentShape(RShape.rect(radius))
        case .wash:
            background(RColor.surfaceWash, in: RShape.rect(radius))
        }
    }

    /// The bars (the session pill, the compose bar): the app's composer at rest (depth.boxShadow.composer.rest, the
    /// voice composer's own stack), in place of `rRaised`'s climbing shadow.
    func v4ComposeSurface(_ radius: CGFloat = V4Look.barRadius) -> some View {
        background(RColor.backgroundRaised, in: RShape.rect(radius))
            .rBoxShadows(RElevation.boxShadowComposerRest, radius: radius)
    }

    /// The ready session's media card: the first-home episode card's stack (the same job: the one session ready to
    /// play), in place of `rRaised`'s climbing shadow.
    @ViewBuilder func v4ReadySurface(_ radius: CGFloat = V4Look.tileRadius) -> some View {
        if V4TileLook.current == .skeu {
            rRaised(radius) // N21: the app's own raised card
        } else {
            background(RColor.backgroundRaised, in: RShape.rect(radius))
                .rBoxShadows(RElevation.boxShadowFirstHomeEpisodeCard, radius: radius)
        }
    }

    /// N9's convex face, now only on the N10 foot's wells and chips. The cards use `rRaised` (N21: he did not approve the gradient face on cards).
    @ViewBuilder func v4Physical(_ radius: CGFloat = V4Look.tileRadius) -> some View {
        if V4ButtonFace.current == .raised {
            // buttons A / N24: the app's own raised button (the cream secondary control), not a face of our own
            rSecondary(radius)
        } else {
            v4ConvexFace(radius)
        }
    }

    private func v4ConvexFace(_ radius: CGFloat) -> some View {
        background {
            ZStack {
                RShape.rect(radius).fill(RColor.backgroundRaised)
                RShape.rect(radius).fill(V4TileLook.skeuFace)
            }
        }
        .rBoxShadows(V4TileLook.skeuStack, radius: radius)
    }
}

/// buttons A / N24 ("Footer round buttons and chips": A, the app's existing raised button): the foot's wells and
/// chips wear `rSecondary`, the cream raised control the rest of the app uses. `-DemoButtonFace today|A`.
enum V4ButtonFace: String {
    /// Today: N9's convex face (a gradient made up for these controls).
    case today
    /// A: the app's raised button.
    case raised = "A"

    static let current: V4ButtonFace = {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-DemoButtonFace"), index + 1 < args.count else { return .today }
        return V4ButtonFace(rawValue: args[index + 1]) ?? .today
    }()
}

/// One stand-in picture, filling its box. A clip drifts a little while it plays, as in the prototype.
struct V4Picture: View {
    let scene: V4Scene
    var playing = false

    var body: some View {
        GeometryReader { proxy in
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !playing)) { context in
                let t = playing ? context.date.timeIntervalSinceReferenceDate : 0
                let side = max(proxy.size.width, proxy.size.height)
                Image(uiImage: Self.image(scene))
                    .resizable()
                    .scaledToFill()
                    .frame(width: side * (playing ? V4Look.clipDrift : V4Look.clipRest), height: side * (playing ? V4Look.clipDrift : V4Look.clipRest))
                    .offset(x: playing ? sin(t * 0.55) * side * 0.02 : 0, y: playing ? (cos(t * 0.4) - 1) * side * 0.01 : 0)
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
            }
        }
    }

    @MainActor private static var cache: [V4Scene: UIImage] = [:]

    @MainActor static func image(_ scene: V4Scene) -> UIImage {
        if let image = cache[scene] { return image }
        let image = Bundle.main.path(forResource: "v4scene-\(scene.rawValue)", ofType: "jpg").flatMap(UIImage.init(contentsOfFile:)) ?? UIImage()
        cache[scene] = image
        return image
    }
}

/// The white print: paper, a frame (6, radius 10; small: 2, radius 4), the picture inside, a soft shadow.
/// D1: the paper's colour follows `-DemoPrint` (today: white in both modes).
struct V4Print<Content: View>: View {
    var small = false
    /// D1 C: the episode's small print (a 3 edge on a 6 corner), with the small print's shadow.
    var episode = false
    var asked = V4PrintLook.current
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme
    /// N44: the look in this mode (E is bare in dark only)
    private var look: V4PrintLook { asked.resolved(dark: scheme == .dark) }

    var body: some View {
        // N38: no frame, the picture alone at the print's own corner
        let frame: CGFloat = !look.framed ? 0 : episode ? V4Look.episodeEdge : (small ? V4Look.markerEdge : V4Look.printEdge)
        let radius: CGFloat = episode ? V4Look.episodeRadius : (small ? V4Look.markerRadius : V4Corner.card(V4Look.figureRadius))
        let light = small || episode
        content
            .clipShape(RShape.rect(radius - frame))
            .padding(frame)
            .v4Paper(radius, look: look, dark: scheme == .dark)
            .shadow(color: V4Look.contact, radius: 0.75, y: 1)
            .shadow(color: V4Look.cast, radius: light ? 2.5 : 7, y: light ? 2 : 6)
            .shadow(color: V4Look.cast.opacity(light ? 0 : 0.35), radius: 17, y: 14)
    }
}

/// The picture's two colours running down into the paper under it (F619): 430 long, soft at the sides.
struct V4Wash: View {
    let scene: V4Scene

    var body: some View {
        let (a, b) = V4Look.tint(scene)
        LinearGradient(colors: [a.opacity(0.30), b.opacity(0.26)], startPoint: .leading, endPoint: .trailing)
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: V4Look.scrim, location: 0.14), .init(color: V4Look.scrim, location: 0.86), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing)
            }
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: V4Look.scrim, location: 28 / V4Look.washHeight), .init(color: V4Look.scrim.opacity(0.42), location: 0.34), .init(color: V4Look.scrim.opacity(0.12), location: 0.70), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
            }
            .frame(height: V4Look.washHeight)
            // the wash runs to the screen's edges, past the gutter
            .padding(.horizontal, -V4Look.gutter)
            .allowsHitTesting(false)
    }
}

/// A picture in the essay: the print the column's width, its wash under it, the caption.
struct V4Figure: View {
    let media: V4Media
    let caption: String
    var height: CGFloat = V4Look.pageHero

    var body: some View {
        VStack(alignment: .leading, spacing: V4Look.pair) {
            V4Print {
                V4Picture(scene: media.scene)
                    .overlay(alignment: .bottomLeading) {
                        if let clip = media.clip { V4ClipBadge(length: clip).padding(V4Look.pair) }
                    }
            }
            .frame(height: height)
            .background(alignment: .top) {
                V4Wash(scene: media.scene).offset(y: height - 28)
            }
            Text(caption)
                .font(V4Look.geist(12))
                .lineSpacing(4)
                .foregroundStyle(V4Look.label)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct V4ClipBadge: View {
    let length: String?
    /// N27: where the picture is from (76 A's top picture), before its length.
    var place: String? = nil

    var body: some View {
        HStack(spacing: V4Look.inside) {
            if let length { Image(systemName: "play.fill").font(V4Look.symbol(9)) }
            Text([place, length].compactMap { $0 }.joined(separator: " · ")).font(V4Look.geist(12))
        }
        .foregroundStyle(RColor.textOnAccent)
        // optically centred: the play glyph's side is a little tighter than the words' side
        .padding(.leading, V4Look.badgeLead)
        .padding(.trailing, V4Look.badgeTrail)
        .frame(height: V4Look.badgeHeight)
        .background(V4Look.scrim.opacity(0.42), in: RShape.pill)
    }
}

/// The five bars on the pill: Retro's in ink, his in blue, still when no one speaks.
struct V4Bars: View {
    let level: Float
    let color: Color

    private static let weights: [Double] = [0.5, 0.9, 0.65, 1, 0.55]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: level < 0.01)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: V4Look.barsGap) {
                ForEach(0 ..< 5, id: \.self) { index in
                    let k = Self.weights[index]
                    let height = 4 + 15 * Double(level) * k * (0.6 + 0.4 * sin(phase * 7 + Double(index) * 1.7))
                    RShape.pill.fill(color).frame(width: V4Look.barsWidth, height: height)
                }
            }
            .frame(height: V4Look.barsHeight)
        }
    }
}

/// The listening glow behind the pill: sky and blue pooled under it, amber on top as he gets louder.
struct V4Glow: View {
    let amount: Double
    let warm: Double

    var body: some View {
        ZStack {
            Ellipse().fill(RadialGradient(colors: [V4Look.sky.opacity(0.45), .clear], center: .center, startRadius: 0, endRadius: 140))
            Ellipse().fill(RadialGradient(colors: [V4Look.accent.opacity(0.38), .clear], center: .bottom, startRadius: 0, endRadius: 120))
            Ellipse().fill(RadialGradient(colors: [V4Look.amber.opacity(0.6 * (0.15 + 0.85 * warm)), .clear], center: .top, startRadius: 0, endRadius: 90))
        }
        .blur(radius: 16)
        .opacity(amount)
        .allowsHitTesting(false)
    }
}

/// A raised circle (36 on top of a page, 56 on the bar, 44 for play).
/// N10 (7 Dec, "the bottom footer where like the actual controls are for this page still look a little fucking weird.
/// We should fix that."): the page's foot, three ways, and today's for comparison. `-DemoFoot today|one|chips|floor`.
/// Every new way: no second mic (the lit mic is "talk"), every action has its word, and the wells are physical (N9).
enum V4FootLook: String {
    /// Today: "carry on from here" in its own pill of three unlabelled wells, over the field and the lit mic.
    case today
    /// One bar: the foot is the field and the lit mic, as on the grid; "go over it" and "listen again" wait at the
    /// end of the page as labelled buttons.
    case one
    /// Two labelled chips over the field, with no pill round them.
    case chips
    /// The whole foot on a solid floor with a hairline edge, so no words show under or between the controls.
    case floor

    static let current: V4FootLook = {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-DemoFoot"), index + 1 < args.count else { return .one }
        return V4FootLook(rawValue: args[index + 1]) ?? .one
    }()

    /// The pause, stop and top wells: physical (N9) in every new way, today's pillow in today's.
    var physicalWells: Bool { self != .today }
    /// The actions sit in the foot (chips, floor), at the end of the page (one), or in today's pill.
    var chipsInFoot: Bool { self == .chips || self == .floor }
}

struct V4Well<Content: View>: View {
    var size: CGFloat = 56
    var ring = false
    /// N9 ("we need the play button to be blue as well"): the lit well, the same blue as the + (`rLit`).
    var lit = false
    /// N45 ("the stop button should be the same style of component as the new journal area ... the only thing
    /// that's convex is the blue buttons"): the well wears the pill's own flat composer surface, not a raised face.
    var flat = false
    @ViewBuilder var content: Content

    var body: some View {
        if flat {
            content
                .foregroundStyle(V4Look.text)
                .frame(width: size, height: size)
                .v4ComposeSurface(size / 2)
                .contentShape(.circle)
        } else if lit {
            content
                .foregroundStyle(RColor.glowPrimaryForeground)
                .frame(width: size, height: size)
                .rLit(size / 2)
                .contentShape(.circle)
        } else {
            plain
        }
    }

    @ViewBuilder private var plain: some View {
        if V4FootLook.current.physicalWells {
            // N10: the same physical object as the cards; the stop's ring is gone (the quiet ring still counts down)
            content
                .foregroundStyle(V4Look.text)
                .frame(width: size, height: size)
                .v4Physical(size / 2)
                .contentShape(.circle)
        } else {
            content
                .foregroundStyle(V4Look.text)
                .frame(width: size, height: size)
                .rRaised(size / 2)
                .overlay {
                    if ring { Circle().stroke(V4Look.accent.opacity(0.45), lineWidth: 1.5) }
                }
                .contentShape(.circle)
        }
    }
}

/// N10: a labelled action on the page (an icon and its word), a physical pill.
struct V4Chip: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: V4Look.pair) {
                Image(systemName: symbol).font(V4Look.symbol(13, .semibold))
                Text(label).font(.subheadline.weight(.medium))
            }
            .foregroundStyle(V4Look.text)
            .padding(.horizontal, V4Look.tileInset)
            .frame(height: V4Look.chipHeight)
            .v4Physical(V4Look.chipHeight / 2)
            .contentShape(.capsule)
        }
        .rPress(haptic: RHaptic.press)
    }
}
#endif

/// N11 / 77 (7 Dec, "inside the new journal, or even when you're listening to a journal from the app, use the heat map
/// animation behind any voice when you're talking back to the agent ... and then it should deliver everything else to
/// you in like a normal way"): when he talks back, his voice is drawn in the heat map. Two readings of "heat map", as
/// before (F226/F232 vs F576/F578), so both are here. `-DemoHeat today|glow|row`. Retro's own turn is unchanged.
enum V4HeatLook: String {
    /// Today: V4Glow (sky, accent, amber) behind the pill and the five accent bars in it.
    case today
    /// A: the Glow Lab heat glow (F257, the app's `RListeningGlow`) blooms behind the bar, driven by his voice.
    case glow
    /// B: his voice's last seconds as the heat row (`RVoiceHeatRow`, F576) inside the pill; today's glow behind.
    case row

    var glows: Bool { self == .glow }

    static let current: V4HeatLook = {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-DemoHeat"), index + 1 < args.count else { return .glow }
        return V4HeatLook(rawValue: args[index + 1]) ?? .glow
    }()
}


extension V4Look {
    /// N23: the keyboard's own move, measured (ours) from the simulator film: it starts at full speed and eases out
    /// (a curve fitted to its top: 0.2, 0.6, 0.2, 1 over 0.35 s; 0.3 s here). The bar starts it as the field asks
    /// for the keys, a few frames before UIKit raises them, so it is never under them.
    static let keyboardMove = Animation.timingCurve(0.2, 0.6, 0.2, 1, duration: 0.3)
    /// N23: the keyboard's usual height as a share of the screen (335 of 874 on this phone), for its first rise.
    static let keyboardShare: CGFloat = 0.38
}

