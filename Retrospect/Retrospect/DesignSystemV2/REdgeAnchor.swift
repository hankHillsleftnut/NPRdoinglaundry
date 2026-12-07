//
//  REdgeAnchor.swift
//  A page's edges (docs/design/progressive-blur.md; founder's pick 14 Nov, F160 and F177): the band
//  is anchored to the screen's own edge, strongest at the status bar and behind the tabs, clear
//  just past the title and just above the mini-player, and never solid.
//
import SwiftUI
import UIKit

/// A page's top edge (`rPageEdges(top:)`): the plain edge, or HD edge B's milk glass (the journal, the Retro Demo).
enum RPageTop: Hashable, Sendable {
    case plain
    case milk
}

/// A page's foot (`rPageEdges(foot:)`): the plain edge, or N1.2's glass foot (podcasts, whose scroll runs under the bar).
enum RPageFoot: Hashable, Sendable {
    case plain
    case glass
}

/// Where a screen-anchored band sits. Pure, so tests pin it.
struct REdgeAnchor: Equatable, Sendable {
    /// From the view's outer edge to the screen's.
    var outside: CGFloat = 0
    /// The view's own inset at that edge (the mini-player's room, the journal's box).
    var inset: CGFloat = 0

    /// How far past the chrome the band is clear.
    /// F556 (founder, 3 Dec: "the blur doesn't eat into the top of any element … everything needs to be at the same
    /// height"): the top band is clear from `blur.edge.clearTop` under the title, the one line where every tab page's
    /// first element rests (`REdgeAnchor.firstRowRest`), so nothing at rest is blurred or faded. F553's softness is the ramp and
    /// the peak, the same as the bottom's; only the bottom's reach is longer, for the mini-player and the box.
    static func clear(_ edge: VerticalEdge) -> CGFloat {
        edge == .top ? RDimension.blurEdgeClearTop : RDimension.blurEdgeClearBottom
    }

    /// F556: where a tab page's first element rests under its title, on every page: at the top band's clear end.
    static let firstRowRest = RDimension.blurEdgeClearTop

    /// How far the band ramps from clear to its strongest: `blur.edge.ramp`, then held to the screen's edge.
    /// The glass foot (N1.2, founder 7 Dec, V1 A, podcasts only): its whole height, so it is strongest only at the
    /// screen's edge and rows under the mini-player and the tabs stay seen, softened, never hidden.
    static func ramp(_ edge: VerticalEdge, glass: Bool = false) -> CGFloat {
        edge == .bottom && glass ? .infinity : RDimension.blurEdgeRamp
    }

    /// The band's height: from its clear end to the screen's edge. `clear` is the Edge Lab's reach (F276).
    /// F553: the same whether the page's title is large or small; the band never shortens or hardens under it.
    func height(_ edge: VerticalEdge, clear: CGFloat? = nil) -> CGFloat {
        max(0, outside) + max(0, inset) + (clear ?? Self.clear(edge))
    }

    /// How far the band is pushed out from the view's own (safe) edge to reach the screen's.
    var offset: CGFloat {
        max(0, outside) + max(0, inset)
    }

    /// The style drawn in that band: the ramp over `blur.edge.ramp`, then held to the screen's edge.
    /// `clear` and `ramp` are the Edge Lab's (F276); nil and the token everywhere in the app.
    func style(from style: RProgressiveBlurStyle, clear: CGFloat? = nil, ramp: CGFloat = RDimension.blurEdgeRamp) -> RProgressiveBlurStyle {
        var anchored = style
        let height = height(style.edge, clear: clear)
        anchored.band = height
        anchored.bandCompact = nil
        anchored.tint?.from = .fraction(0)
        anchored.tint?.solidFrom = .fromOuterEdge(max(0, height - ramp))
        return anchored
    }

    @MainActor static var screenHeight: CGFloat {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first?.keyWindow?.bounds.height ?? scenes.first?.screen.bounds.height ?? 0
    }
}

/// A page's edge, anchored to the screen's.
struct REdgeAnchoredModifier: ViewModifier {
    let style: RProgressiveBlurStyle
    let active: Bool
    /// Floating chrome the page measured itself (the journal's box), on top of its safe-area inset.
    let bottomInset: CGFloat?

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.rForceBlurFallback) private var forceFallback
    /// F276: the Edge Lab's values; nil in the app (the tokens).
    @Environment(\.rEdgeTuning) private var tuning
    /// Increase Contrast: the milk top and the glass foot draw the plain page edges (`plainEdge`).
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var anchor = REdgeAnchor()
    /// Whether rows are, or can come, under the band; nil until the scroll view inside says (or with none inside).
    @State private var rowsUnder: Bool?
    /// HD edge B: how far content has passed under a milk top edge, up to `blur.edge.wakeTop` (then it holds still).
    @State private var milkTravel: CGFloat = 0

    /// F555 (founder, 3 Dec: "goals and You and journaling … should have a blur as well as the fade, not just the
    /// fade"): the material is laid whenever something is, or can come, under the band: the rows run past their room,
    /// or the page is off its rest (scrolled, or rubber-banding under a pull). With every first row resting at the
    /// band's clear end (F556) that is every moment the blur could be seen. A page that fits and is standing still
    /// has nothing under its edges, so it keeps the colour ramp alone and pays no backdrop passes (PERF-AUDIT-1 A4,
    /// F381). Unknown (no scroll view inside, or not measured yet) keeps the material. Reduce Transparency draws
    /// the colour alone.
    static func blurs(active: Bool, colourOnly: Bool, rowsUnder: Bool?) -> Bool {
        active && !colourOnly && rowsUnder != false
    }

    /// Whether a scroll view's rows run past its room; nil before it has a size.
    static func overflow(content: CGFloat, container: CGFloat, insets: CGFloat) -> Bool? {
        guard container > 0 else { return nil }
        return content > container - insets + RDimension.sizeBorderHairline
    }

    /// Whether anything is, or can come, under the page's edges: the rows overflow, or the content is off its rest
    /// (`offset` from the top's rest: scrolled, or pulled either way). Nil before the scroll view has a size.
    static func rowsUnder(content: CGFloat, container: CGFloat, insets: CGFloat, offset: CGFloat) -> Bool? {
        guard let overflow = overflow(content: content, container: container, insets: insets) else { return nil }
        return overflow || abs(offset) > RDimension.sizeBorderHairline
    }

    /// HD edge B: 0 asleep to 1 awake, in step with the content passing under the edge.
    static func milkWake(travel: CGFloat) -> CGFloat {
        min(max((travel.isNaN ? 0 : travel) / RDimension.blurEdgeWakeTop, 0), 1)
    }

    /// HD edge B: the clear end below the title, reaching `blur.edge.reachTop` further as the edge wakes.
    static func milkClear(wake: CGFloat) -> CGFloat {
        RDimension.blurEdgeClearTop + RDimension.blurEdgeReachTop * min(max(wake, 0), 1)
    }

    /// The style this edge draws: Increase Contrast steps the milk top and the glass foot back to the plain edges.
    static func drawn(_ style: RProgressiveBlurStyle, increasedContrast: Bool) -> RProgressiveBlurStyle {
        increasedContrast ? style.plainEdge : style
    }

    /// How far the band ramps: the glass foot over its whole height, unless the colour carries the edge alone
    /// (Reduce Transparency), where the foot turns solid over `blur.edge.ramp` as every edge does.
    static func ramp(_ style: RProgressiveBlurStyle, colourOnly: Bool) -> CGFloat {
        // N41: the firmer feet reach solid canvas sooner (A over 120 pt, B over 80 pt from the clear line)
        if style.glassFoot && !colourOnly {
            switch RGlassFootFirmness.current {
            case .firm: return 120 // literal-ok: N41 demo version A
            case .solidUnderBar: return 80 // literal-ok: N41 demo version B
            default: break
            }
        }
        return REdgeAnchor.ramp(style.edge, glass: style.glassFoot && !colourOnly)
    }

    private var drawnStyle: RProgressiveBlurStyle {
        Self.drawn(style, increasedContrast: contrast == .increased)
    }

    func body(content: Content) -> some View {
        let style = drawnStyle
        let edge = style.edge
        let milk = style.milkGlass && edge == .top && tuning == nil
        let milkWake = Self.milkWake(travel: milkTravel)
        let colourOnly = reduceTransparency || forceFallback
        let screen = REdgeAnchor.screenHeight
        let given = max(0, bottomInset ?? 0)
        let tuned = tuning?.edge(edge)
        let clear = tuned.map { CGFloat($0.reach) } ?? (milk ? Self.milkClear(wake: milkWake) : nil)
        // N1.2: the glass foot ramps over its whole height (to the screen's edge), every other edge over `blur.edge.ramp`
        let ramp = tuned.map { CGFloat($0.ramp) } ?? Self.ramp(style, colourOnly: colourOnly)
        content
            .modifier(SystemEdgeHidden(edge: edge))
            // at rest, and at the end of the scroll, the last row sits clear of the band
            .modifier(RestMargin(length: edge == .bottom ? clear ?? REdgeAnchor.clear(edge) : nil))
            .onScrollGeometryChange(for: Bool?.self) { geometry in
                Self.rowsUnder(
                    content: geometry.contentSize.height, container: geometry.containerSize.height,
                    insets: geometry.contentInsets.top + geometry.contentInsets.bottom,
                    offset: geometry.contentOffset.y + geometry.contentInsets.top
                )
            } action: { _, now in
                rowsUnder = now
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                milk ? min(max(geometry.contentOffset.y + geometry.contentInsets.top, 0), RDimension.blurEdgeWakeTop) : 0
            } action: { _, now in
                milkTravel = now
            }
            .overlay(alignment: edge == .top ? .top : .bottom) {
                RBlurBand(
                    style: anchor.style(from: tuned.map { style.tuned($0) } ?? style, clear: clear, ramp: ramp),
                    band: anchor.height(edge, clear: clear),
                    blur: Self.blurs(active: active, colourOnly: colourOnly, rowsUnder: rowsUnder),
                    colourOnly: colourOnly,
                    // the milk grows in with what passes under it; the colour-only edge has nothing to wake for
                    wake: milk && !colourOnly ? milkWake : 1
                )
                .offset(y: edge == .top ? -anchor.offset : anchor.offset)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .background {
                Color.clear.onGeometryChange(for: REdgeAnchor.self) { proxy in
                    let frame = proxy.frame(in: .global)
                    return edge == .top
                        ? REdgeAnchor(outside: frame.minY, inset: 0)
                        : REdgeAnchor(outside: screen - frame.maxY - given, inset: proxy.safeAreaInsets.bottom + given)
                } action: { anchor = $0 }
            }
    }
}

/// Every page and sheet gets the same edges (F244): the founder asked for the top and bottom
/// blur across the whole app, not only the tab pages.
extension RProgressiveBlurStyle {
    /// A page's bottom edge anywhere (F244): the shell's edge, anchored to the screen's bottom, on
    /// the page's own surface, for a pushed page whose rows run on to the screen's bottom.
    /// `.glass` (N1.2, founder 7 Dec, V1 A, picked on podcasts): the colour ramps over the whole foot to
    /// `blur.edge.peakFoot` at the screen's edge, for a page whose scroll runs on under the bar.
    static func pageBottom(tint surface: Color = RColor.backgroundCanvas, foot: RPageFoot = .plain) -> Self {
        var style = tabBarBlend
        style.tint?.start = surface
        style.tint?.end = surface
        if foot == .glass {
            style.tint?.endOpacity = RNumber.blurEdgePeakFoot
            style.glassFoot = true
            // N41 (founder 7 Dec: "the bottom area ... is too translucent"): a firmer foot, behind `-DemoFootGlass A|B|C`.
            switch RGlassFootFirmness.current {
            case .today: break
            case .firm, .solidUnderBar:
                style.tint?.endOpacity = 1
            case .plain:
                return pageBottom(tint: surface, foot: .plain)
            case .milk, .milkLight, .milkFirm:
                // N47: a milky veil over the blur, never solid. The colour waits for the blur (it starts 12% in),
                // the steps are at full strength 70% down, and the veil eases to its peak at the screen's edge.
                let milk = surface == RColor.backgroundCanvas ? RColor.backgroundMilk : surface
                style.tint = RBlurTint(
                    start: milk, startOpacity: 0, end: milk,
                    endOpacity: RGlassFootFirmness.current.peak,
                    from: .fraction(0.12), solidFrom: .fraction(1), // literal-ok: N47 demo
                    curve: .glass(peak: RGlassFootFirmness.current.peak)
                )
                style.blurLead = 0.7 // literal-ok: N47 demo
            }
        }
        return style
    }

    /// A clipped scroll view's top edge (F244): a sheet's list under its header, or a page's list
    /// between fixed controls. A band at the scroll view's own top that wakes with the scroll over
    /// `blur.steps.wake`, ramping over `blur.edge.ramp` to `blur.edge.peak` on the surface, so a row
    /// is at its faintest where the clip cuts it. Not anchored: the screen's edge isn't there.
    static func insetTop(tint surface: Color = RColor.backgroundRaised) -> Self {
        Self(
            edge: .top,
            band: RDimension.blurEdgeRamp,
            bandCompact: nil,
            maxRadius: RDimension.blurTabMax,
            saturation: 1,
            tint: RBlurTint(
                start: surface,
                startOpacity: 0,
                end: surface,
                endOpacity: RNumber.blurEdgePeak,
                from: .fraction(0),
                solidFrom: .fraction(1),
                curve: .fadeToCanvas
            )
        )
    }

    /// A clipped scroll view's bottom edge (F244): a band at the scroll view's own bottom, above
    /// whatever sits under the list (pills, a button, a composer), ramping to `blur.edge.peakBottom`.
    static func insetBottom(tint surface: Color = RColor.backgroundRaised) -> Self {
        Self(
            edge: .bottom,
            band: RDimension.blurEdgeRamp,
            bandCompact: nil,
            maxRadius: RDimension.blurTabMax,
            saturation: 1,
            tint: RBlurTint(
                start: surface,
                startOpacity: 0,
                end: surface,
                endOpacity: RNumber.blurEdgePeakBottom,
                from: .fraction(0),
                solidFrom: .fraction(1),
                curve: .fadeToCanvas
            )
        )
    }
}

extension View {
    /// A full-screen page's two edges (F244), on the scroll view: rows run on under the page's top
    /// bar to the status bar and under its foot to the screen's bottom, softening, strongest at the
    /// screens' edges (`pageTop`, `pageBottom`). The page draws its top bar above the scroll view
    /// (`zIndex`), as podcasts does. `surface` is the page's colour; nil for a page on a wash.
    /// `bottomInset`: room the page runs on through below its own end (podcasts under the shell's tab bar, N1.2),
    /// so the foot's band still starts its clear line above the mini-player.
    /// `top: .milk` (HD edge B): the journal and the Retro Demo sessions page only. `foot: .glass` (N1.2, V1 A):
    /// podcasts only, the one page whose scroll runs on under the bar. Every other page keeps the plain edges.
    func rPageEdges(
        active: Bool = true,
        surface: Color? = RColor.backgroundCanvas,
        bottomInset: CGFloat? = nil,
        top: RPageTop = .plain,
        foot: RPageFoot = .plain
    ) -> some View {
        scrollClipDisabled()
            .rProgressiveBlur(.pageTop(tint: surface, top: top), active: active)
            .rProgressiveBlur(.pageBottom(tint: surface ?? RColor.backgroundCanvas, foot: foot), active: active, bottomInset: bottomInset)
    }

    /// A clipped scroll view's two edges (F244): a sheet's list, or a page's list between fixed
    /// controls (first run). Bands at its own top and bottom on `surface` (a sheet's is raised), the
    /// same ramp and strength as a page's edges.
    func rInsetEdges(active: Bool = true, surface: Color = RColor.backgroundRaised) -> some View {
        rProgressiveBlur(.insetTop(tint: surface), active: active)
            .rProgressiveBlur(.insetBottom(tint: surface), active: active)
    }
}


/// N41: how firm the podcasts glass foot is. Today (0.88 over the whole foot) stays the default.
/// A: solid canvas 120 pt below the clear line (rows show faintly under the mini player, none under the tabs).
/// B: solid 80 pt below it (only the top of the foot shows rows through).
/// C: the plain edge every other page has (0.94 over the 64 pt ramp, no glass).
enum RGlassFootFirmness: String {
    case today, firm = "A", solidUnderBar = "B", plain = "C"
    /// N47: milk glass over the blur, peaking at 93% (D), 90% (E) or 96% (F) at the screen's edge.
    case milk = "D", milkLight = "E", milkFirm = "F"
    var peak: Double {
        switch self {
        case .milkLight: 0.9 // literal-ok: N47 demo
        case .milkFirm: 0.96 // literal-ok: N47 demo
        default: 0.93 // literal-ok: N47 demo
        }
    }
    static var current: Self { Self(rawValue: UserDefaults.standard.string(forKey: "DemoFootGlass") ?? "") ?? .today }
}
