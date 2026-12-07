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
    static let pageTop: CGFloat = 126
    static let pageHero: CGFloat = 216
    static let inside: CGFloat = 4
    static let pair: CGFloat = 8
    static let item: CGFloat = 12
    static let group: CGFloat = 24
    static let section: CGFloat = 40
    static let barHeight: CGFloat = 56

    // the prototype's colours (RColor light / dark)
    static let paper = Color(red: 0.992, green: 0.988, blue: 0.980) // #FDFCFA
    static let printInk = Color(red: 0.106, green: 0.102, blue: 0.094) // #1B1A18
    static let printLabel = Color(red: 0.435, green: 0.424, blue: 0.404) // #6F6C67
    static let newDot = Color(red: 0.498, green: 0.804, blue: 1) // #7FCDFF
    static let sky = Color(red: 0.263, green: 0.718, blue: 1) // #43B7FF
    static let amber = Color(red: 0.906, green: 0.647, blue: 0.118) // #E7A51E

    static var canvas: Color { RColor.backgroundCanvas }
    static var raised: Color { RColor.backgroundRaised }
    static var underlay: Color { RColor.backgroundUnderlay }
    static var text: Color { RColor.textPrimary }
    static var label: Color { RColor.textLabel }
    static var accent: Color { RColor.accentDefault }
    /// The wash on the sentence being read (#E3F2FD light).
    static var reading: Color { Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.184, green: 0.659, blue: 0.941, alpha: 0.16) : UIColor(red: 0.890, green: 0.949, blue: 0.992, alpha: 1) }) }
    static var waveIdle: Color { Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.306, green: 0.294, blue: 0.275, alpha: 1) : UIColor(red: 0.776, green: 0.761, blue: 0.745, alpha: 1) }) }
    static var strokeOuter: Color { Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.07) : UIColor(red: 0.157, green: 0.141, blue: 0.118, alpha: 0.10) }) }
    static var cast: Color { Color(red: 0.275, green: 0.204, blue: 0.118).opacity(0.16) }
    static var contact: Color { Color(red: 0.227, green: 0.173, blue: 0.110).opacity(0.10) }

    // MARK: Type

    static func ink(_ size: CGFloat) -> Font {
        .custom(ExposureFont.postScriptName(axis: -20, italic: false), fixedSize: size)
    }

    static func serif(_ size: CGFloat) -> Font {
        RFamily.display(opticalSize: min(24, max(12, size)), size: size).map { Font($0) } ?? .custom(RFamily.display, fixedSize: size)
    }

    static func geist(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom(RFamily.label(weight), fixedSize: size)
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
        case .dusk: (Color(red: 208 / 255, green: 112 / 255, blue: 95 / 255), Color(red: 95 / 255, green: 83 / 255, blue: 132 / 255))
        case .path: (Color(red: 169 / 255, green: 195 / 255, blue: 137 / 255), Color(red: 234 / 255, green: 223 / 255, blue: 194 / 255))
        case .desk: (Color(red: 234 / 255, green: 223 / 255, blue: 207 / 255), Color(red: 255 / 255, green: 223 / 255, blue: 160 / 255))
        case .sea: (Color(red: 60 / 255, green: 134 / 255, blue: 191 / 255), Color(red: 241 / 255, green: 230 / 255, blue: 214 / 255))
        case .table: (Color(red: 138 / 255, green: 94 / 255, blue: 61 / 255), Color(red: 239 / 255, green: 231 / 255, blue: 218 / 255))
        case .road: (Color(red: 156 / 255, green: 200 / 255, blue: 238 / 255), Color(red: 126 / 255, green: 156 / 255, blue: 119 / 255))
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
enum V4TileLook: String {
    case card, page, wash

    static let current: V4TileLook = {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-DemoTileLook"), index + 1 < args.count else { return .card }
        return V4TileLook(rawValue: args[index + 1]) ?? .card
    }()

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
        case .card:
            background(RColor.backgroundRaised, in: RShape.rect(radius))
                .rBoxShadows(V4TileLook.cardStack, radius: radius)
        case .page:
            contentShape(RShape.rect(radius))
        case .wash:
            background(RColor.surfaceWash, in: RShape.rect(radius))
        }
    }

    /// The ready session's media card: the first-home episode card's stack (the same job: the one session ready to
    /// play), in place of `rRaised`'s climbing shadow.
    func v4ReadySurface(_ radius: CGFloat = V4Look.tileRadius) -> some View {
        background(RColor.backgroundRaised, in: RShape.rect(radius))
            .rBoxShadows(RElevation.boxShadowFirstHomeEpisodeCard, radius: radius)
    }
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
                    .frame(width: side * (playing ? 1.06 : 1), height: side * (playing ? 1.06 : 1))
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
struct V4Print<Content: View>: View {
    var small = false
    @ViewBuilder var content: Content

    var body: some View {
        let frame: CGFloat = small ? 2 : 6
        let radius: CGFloat = small ? 4 : 10
        content
            .clipShape(.rect(cornerRadius: radius - frame))
            .padding(frame)
            .background(V4Look.paper, in: .rect(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(V4Look.strokeOuter, lineWidth: 0.5))
            .shadow(color: V4Look.contact, radius: 0.75, y: 1)
            .shadow(color: V4Look.cast, radius: small ? 2.5 : 7, y: small ? 2 : 6)
            .shadow(color: V4Look.cast.opacity(small ? 0 : 0.35), radius: 17, y: 14)
    }
}

/// The picture's two colours running down into the paper under it (F619): 430 long, soft at the sides.
struct V4Wash: View {
    let scene: V4Scene

    var body: some View {
        let (a, b) = V4Look.tint(scene)
        LinearGradient(colors: [a.opacity(0.30), b.opacity(0.26)], startPoint: .leading, endPoint: .trailing)
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.14), .init(color: .black, location: 0.86), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing)
            }
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 28 / 430), .init(color: .black.opacity(0.42), location: 0.34), .init(color: .black.opacity(0.12), location: 0.70), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
            }
            .frame(height: 430)
            .padding(.horizontal, -24)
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
                        if let clip = media.clip { V4ClipBadge(length: clip).padding(8) }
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
    let length: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "play.fill").font(.system(size: 9))
            Text(length).font(V4Look.geist(12))
        }
        .foregroundStyle(.white)
        .padding(.leading, 7)
        .padding(.trailing, 9)
        .frame(height: 24)
        .background(.black.opacity(0.42), in: .capsule)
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
            HStack(spacing: 2.5) {
                ForEach(0 ..< 5, id: \.self) { index in
                    let k = Self.weights[index]
                    let height = 4 + 15 * Double(level) * k * (0.6 + 0.4 * sin(phase * 7 + Double(index) * 1.7))
                    Capsule().fill(color).frame(width: 3, height: height)
                }
            }
            .frame(height: 22)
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
struct V4Well<Content: View>: View {
    var size: CGFloat = 56
    var ring = false
    @ViewBuilder var content: Content

    var body: some View {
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
#endif
