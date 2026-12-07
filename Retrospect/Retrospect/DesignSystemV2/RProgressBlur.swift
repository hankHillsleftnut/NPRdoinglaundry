//
//  RProgressBlur.swift
//  UI0.1: the progressive blur at scroll edges (docs/design/progressive-blur.md, which wins over
//  Paper: Paper fakes it with stacked copies). Content softens as it leaves, with no line where
//  the blur starts, under the page's own colour.
//
//  Material steps (founder's pick, F138): five of Apple's thinnest materials per edge, each drawn
//  smaller with a plain transform so it blurs less, each fading in through its own mask, so the
//  blur adds up towards the edge. The colour ramp sits on top. Every step is a backdrop layer the
//  system draws: nothing runs in the app while a page scrolls. Public API only; never the private
//  variable-blur filter, a shader, or a blurred copy of the content.
//  Reduce Transparency: no blur; the colour ramp only, opaque at the outer edge.
//
import SwiftUI
import UIKit

/// A place across a band, from its inner edge to its outer edge.
enum RBandPosition: Hashable, Sendable {
    /// A fraction of the band: 0 at the inner edge, 1 at the outer edge.
    case fraction(CGFloat)
    /// This many points in from the outer edge, whatever the band's height.
    case fromOuterEdge(CGFloat)

    func resolved(in band: CGFloat) -> CGFloat {
        switch self {
        case let .fraction(value):
            min(max(value, 0), 1)
        case let .fromOuterEdge(points):
            band > 0 ? min(max(1 - points / band, 0), 1) : 0
        }
    }
}

/// How the colour wash over a band runs: clear (at `startOpacity`) until `from`, rising to
/// `endOpacity` by `solidFrom`, then steady to the outer edge. Colours are stored opaque, with
/// their opacities apart, so Reduce Transparency can really end at full strength.
struct RBlurTint: Hashable, Sendable {
    var start: Color
    var startOpacity: Double
    var end: Color
    var endOpacity: Double
    var from: RBandPosition
    var solidFrom: RBandPosition
    /// How the opacity runs between `from` and `solidFrom`.
    var curve: RTintCurve = .straight
}

/// The shape of a tint's rise across its band.
enum RTintCurve: Hashable, Sendable {
    /// Two stops: a straight ramp.
    case straight
    /// `gradient.fadeToCanvas` (principles/gradients.md rule 5): 13 stops on a smoothstep curve, so
    /// there is no visible line where the fade starts or where it reaches the colour.
    case fadeToCanvas
    /// F276 Edge Lab: `fadeToCanvas` bent by this power (under 1 the colour rises sooner, over 1 later).
    case shaped(Double)
    /// N47 milk glass foot: an even fall in what shows through, eased at both ends. The share of the content
    /// left visible goes (1 - peak)^S(t), S being smootherstep, so each step down the foot takes away the same
    /// share of what is left (the eye reads contrast as a ratio), with no slope at either end and no line.
    case glass(peak: Double)

    /// The opacity at each stop, 0 at the start to 1 at the end, evenly spaced.
    var stops: [Double] {
        switch self {
        case .straight:
            [0, 1]
        case .fadeToCanvas:
            Self.fadeToCanvasStops
        case let .shaped(power):
            Self.fadeToCanvasStops.map { pow($0, max(power, 0.05)) }
        case let .glass(peak):
            Self.glassStops(peak: peak)
        }
    }

    /// N47: 25 stops of 1 - (1 - peak)^smootherstep(t), as a share of `peak` (the gradient scales it back).
    static func glassStops(peak: Double) -> [Double] {
        let p = min(max(peak, 0.01), 0.999) // literal-ok: keeps the log finite
        return (0...24).map { index in // literal-ok: stop count
            let t = Double(index) / 24 // literal-ok: stop count
            let eased = t * t * t * (t * (t * 6 - 15) + 10) // literal-ok: smootherstep
            return (1 - pow(1 - p, eased)) / p
        }
    }

    /// the token's recipe, transcribed (gradients are hand-built Swift: to-swift.mjs leaves them)
    private static let fadeToCanvasStops: [Double] = [0, 0.013, 0.057, 0.13, 0.227, 0.341, 0.467, 0.595, 0.719, 0.83, 0.919, 0.978, 1]
}

/// One edge's progressive blur. Presets carry the values from progressive-blur.md as tokens.
struct RProgressiveBlurStyle: Hashable, Sendable {
    var edge: VerticalEdge
    var band: CGFloat
    /// The band on short screens (`layout.compactHeight`); nil keeps `band`.
    var bandCompact: CGFloat?
    var maxRadius: CGFloat
    var saturation: Double
    var tint: RBlurTint?
    /// Kept for the presets that set it. Every edge is drawn with the material steps on every iOS
    /// now (the system soft edge only blurs inside a scroll view's own bars), so it switches nothing.
    var maskedBlur = false
    /// The band belongs to a page with floating chrome over its end (the journal's composer, the
    /// mini-player's room). The fade ends at that chrome's top and the colour stays solid behind it
    /// down to the page's end, so nothing shows around it; the scroll content gets a bottom margin
    /// of the band, so the last row is clear of the fade at rest.
    var underPageInsets = false

    /// The band on this screen (`layout.compactHeight` takes the compact one).
    func band(compact: Bool) -> CGFloat {
        compact ? (bandCompact ?? band) : band
    }

    /// A page's edge (founder's pick, 14 Nov, F160 and F177): the band is anchored to the screen's
    /// own edge. It runs from the status bar (or from behind the tabs) to just past the chrome
    /// that floats there, ramps over `blur.edge.ramp` from clear to its strongest and holds that
    /// to the screen's edge. Its height comes from the screen, not from `band`.
    var anchorsToScreen = false
    /// HD edge B (N4.9, the milk glass): a top edge that grows in with the content passing under it over
    /// `blur.edge.wakeTop`, reaching `blur.edge.reachTop` further below the title once awake. Off for every other edge.
    var milkGlass = false
    /// What carries the edge alone under Reduce Transparency, when the tint is not the page's own colour (the milk):
    /// the page colour, opaque at the outer edge. Nil keeps the tint's colour.
    var colourOnlyTint: Color?
    /// N1.2 (V1 A, podcasts only, `pageBottom(foot: .glass)`): the foot ramps over its whole height. Off elsewhere.
    var glassFoot = false
    /// N47 milk foot: the share of the band, from its inner side, the material steps reach full strength over,
    /// so the blur leads the colour and text softens before it is veiled. Nil: the colour's own solid point.
    var blurLead: CGFloat?

    /// Increase Contrast: the milk top and the glass foot step back to the plain page edges (no lighter, thinner veil).
    var plainEdge: Self {
        if milkGlass {
            return .pageTop(tint: colourOnlyTint)
        }
        if glassFoot {
            return .pageBottom(tint: tint?.end ?? RColor.backgroundCanvas)
        }
        return self
    }

    /// How much of the band the blur covers, from its inner edge: up to where the colour ramp turns
    /// solid, as nothing shows through past that. A ramp that never turns solid leaves the whole band.
    func blurZone(in band: CGFloat) -> CGFloat {
        if let blurLead { return blurLead }
        guard let tint else { return 1 }
        return max(tint.from.resolved(in: band), tint.solidFrom.resolved(in: band))
    }

    /// The tab edge inside the shell is the shell's; every other style is its own.
    func inShell(_ shellTabEdge: RProgressiveBlurStyle?) -> Self {
        self == .tabEdge ? (shellTabEdge ?? self) : self
    }

    /// Finish the fade above floating chrome, then keep canvas opaque through its inset.
    func coveringBottomInset(_ inset: CGFloat) -> Self {
        var covered = self
        covered.tint?.solidFrom = .fromOuterEdge(max(0, inset))
        return covered
    }

    /// The shell's tab bar: every tab page's bottom edge inside the shell (`\.rShellTabEdge`).
    /// Anchored to the screen's bottom: clear `blur.edge.clearBottom` above whatever floats over the
    /// page's end (the mini-player, the journal's box), ramping over `blur.edge.ramp` to its
    /// strongest (`blur.tab.max`, the canvas at `blur.edge.peakBottom`) and holding that behind the
    /// tabs to the screen's edge. Never solid: rows stay barely visible behind the bar (F241). The
    /// last row rests clear of it. The glass foot (N1.2, podcasts only) is `pageBottom(foot: .glass)`.
    static let tabBarBlend = Self(
        edge: .bottom,
        band: RDimension.blurEdgeRamp,
        bandCompact: nil,
        maxRadius: RDimension.blurTabMax,
        saturation: RNumber.blurTabSaturation,
        tint: RBlurTint(
            start: RColor.backgroundCanvas,
            startOpacity: 0,
            end: RColor.backgroundCanvas,
            endOpacity: RNumber.blurEdgePeakBottom,
            from: .fraction(0),
            solidFrom: .fraction(1),
            curve: .fadeToCanvas
        ),
        maskedBlur: true,
        underPageInsets: true,
        anchorsToScreen: true
    )

    /// Tab screens: above the tab bar. The blur keeps colour as it is (no saturation boost, F241), the canvas tint
    /// covers only the bottom of the band, and under the bar itself the page is opaque canvas.
    static let tabEdge = Self(
        edge: .bottom,
        band: RDimension.blurTabBand,
        bandCompact: RDimension.blurTabBandCompact,
        maxRadius: RDimension.blurTabMax,
        saturation: RNumber.blurTabSaturation,
        tint: RBlurTint(
            start: RColor.backgroundCanvas,
            startOpacity: 0,
            end: RColor.backgroundCanvas,
            endOpacity: RNumber.opacityDisabled,
            from: .fromOuterEdge(RDimension.blurTabTint),
            solidFrom: .fraction(1)
        )
    )

    /// The journal's top edge under the bar; its band grows with scroll (pass `band` from the offset).
    static let journalTop = Self(
        edge: .top,
        band: RDimension.blurJournalTopBand,
        bandCompact: nil,
        maxRadius: RDimension.blurJournalTopMax,
        saturation: 1,
        tint: RBlurTint(
            start: RColor.backgroundCanvas,
            startOpacity: 0,
            end: RColor.backgroundCanvas,
            endOpacity: 1,
            from: .fraction(0),
            solidFrom: .fraction(1)
        )
    )

    /// A page's top edge (Soft Edge `pageTop`, interaction-patterns.md). Anchored to the screen's
    /// top: strongest at the status bar, ramping over `blur.edge.ramp` to clear `blur.edge.clearTop` below the title,
    /// where the first row rests, so a page at rest is crisp. Rows pass under the title: the page draws its title
    /// above its scroll view and leaves the scroll unclipped. Pass `tint: nil` for a page whose surface is not one
    /// colour (a wash), so no mismatched strip shows.
    /// HD edge B (N4.9, founder 7 Dec: "9. B", picked on the journal and the Retro Demo sessions page): `.milk` on
    /// the page's own canvas is milk glass: `background.milk` at `blur.edge.peakMilk` over `blur.edge.maxTop` of
    /// blur, waking over `blur.edge.wakeTop` of content and reaching `blur.edge.reachTop` further once awake. Every
    /// other page, and another surface (the drawer's), keeps the plain edge, as before.
    static func pageTop(tint surface: Color? = RColor.backgroundCanvas, top: RPageTop = .plain) -> Self {
        let milk = top == .milk && surface == RColor.backgroundCanvas
        let colour = milk ? RColor.backgroundMilk : surface
        var style = Self(
            edge: .top,
            band: RDimension.blurEdgeRamp,
            bandCompact: nil,
            maxRadius: milk ? RDimension.blurEdgeMaxTop : RDimension.blurTabMax,
            saturation: 1,
            tint: colour.map {
                RBlurTint(
                    start: $0,
                    startOpacity: 0,
                    end: $0,
                    // F553: as strong as the bottom edge, no harsher; the milk a touch lighter so it reads as glass
                    endOpacity: milk ? RNumber.blurEdgePeakMilk : RNumber.blurEdgePeakBottom,
                    from: .fraction(0),
                    solidFrom: .fraction(1),
                    curve: .fadeToCanvas
                )
            },
            anchorsToScreen: true
        )
        style.milkGlass = milk
        style.colourOnlyTint = milk ? surface : nil
        return style
    }

    /// Transcript fade geometry. TranscriptColumn applies a per-line alpha mask, without blur or tint.
    static let transcriptTop = Self(
        edge: .top,
        band: RDimension.space8,
        bandCompact: nil,
        maxRadius: RDimension.space0,
        saturation: 1,
        tint: nil
    )

    /// The transcript's bottom fade, using the same per-line mask as its top.
    static let transcriptBottom = Self(
        edge: .bottom,
        band: RDimension.space12,
        bandCompact: nil,
        maxRadius: RDimension.space0,
        saturation: 1,
        tint: nil
    )

    /// The drawer's foot: canvas easing into the underlay.
    static let drawerFoot = Self(
        edge: .bottom,
        band: RDimension.blurDrawerFootBand,
        bandCompact: nil,
        maxRadius: RDimension.blurDrawerFootMax,
        saturation: 1,
        tint: RBlurTint(
            start: RColor.backgroundCanvas,
            startOpacity: 0,
            end: RColor.backgroundUnderlay,
            endOpacity: 1,
            from: .fraction(0),
            solidFrom: .fraction(1)
        )
    )
}

/// An explicit page inset keeps the fade anchored at the tabs, below floating chrome.
struct RBottomBlurLayout {
    let band: CGFloat
    let inset: CGFloat

    var height: CGFloat {
        band + offset
    }

    var offset: CGFloat {
        max(0, inset)
    }

    var restMargin: CGFloat {
        band
    }
}

extension View {
    /// A progressive blur at one edge of this view, usually a scroll view's container.
    /// `active: false` switches the blur off. The tint and content margins remain in place; scroll
    /// geometry can drive blur activity without changing layout. A page's edges (`pageTop`,
    /// the shell's tab edge) are anchored to the screen's own edges (REdgeAnchor.swift); a band at the
    /// view's own top edge (the journal's) wakes with the scroll inside, over `blur.steps.wake`.
    /// `bottomInset` reserves measured floating chrome: the fade ends above it and covers down to the tabs.
    func rProgressiveBlur(_ style: RProgressiveBlurStyle, active: Bool = true, bottomInset: CGFloat? = nil) -> some View {
        modifier(REdgeSwitch(style: style, active: active, bottomInset: bottomInset))
    }

    /// Spelled out, for a surface without a preset.
    func rProgressiveBlur(
        edge: VerticalEdge,
        band: CGFloat,
        maxRadius: CGFloat,
        saturation: Double = 1,
        tint: RBlurTint?,
        active: Bool = true
    ) -> some View {
        rProgressiveBlur(
            RProgressiveBlurStyle(edge: edge, band: band, bandCompact: nil, maxRadius: maxRadius, saturation: saturation, tint: tint),
            active: active
        )
    }

    /// Reads the window's height once at the root and tells every view below whether the screen
    /// is short (`layout.compactHeight`), from the first frame. Apply it at the app's root.
    func rReadsScreenHeight() -> some View {
        GeometryReader { proxy in
            let height = proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
            // Fill the reader and centre, as the root laid out before it was wrapped.
            self.frame(maxWidth: .infinity, maxHeight: .infinity)
                .environment(\.rCompactHeight, height < RDimension.layoutCompactHeight)
        }
    }
}

extension EnvironmentValues {
    /// A short screen (iPhone SE): compact bands and tighter rhythm. Set by `rReadsScreenHeight()`.
    @Entry var rCompactHeight = false
    /// Draws every edge below as the colour ramp alone, as Reduce Transparency does: for comparing
    /// the two side by side, and the switch to reach for if a future iOS breaks the material steps.
    @Entry var rForceBlurFallback = false
    /// Set by the shell: what a page's `.tabEdge` draws inside it (the shell's `tabBarBlend`, which
    /// ends opaque at the bar). nil outside the shell, where `.tabEdge` is itself.
    @Entry var rShellTabEdge: RProgressiveBlurStyle?
}

/// Picks how an edge is drawn: anchored to the screen (a page's edges), or a band at the view's own edge.
private struct REdgeSwitch: ViewModifier {
    let style: RProgressiveBlurStyle
    let active: Bool
    let bottomInset: CGFloat?

    @Environment(\.rShellTabEdge) private var shellTabEdge

    func body(content: Content) -> some View {
        let resolved = style.inShell(shellTabEdge ?? (bottomInset == nil ? nil : .tabBarBlend))
        if resolved.anchorsToScreen {
            content.modifier(REdgeAnchoredModifier(style: resolved, active: active, bottomInset: bottomInset))
        } else {
            content.modifier(RProgressiveBlurModifier(style: style, active: active, bottomInset: bottomInset))
        }
    }
}

private struct RProgressiveBlurModifier: ViewModifier {
    let requested: RProgressiveBlurStyle
    let active: Bool
    let explicitBottomInset: CGFloat?

    init(style: RProgressiveBlurStyle, active: Bool, bottomInset: CGFloat?) {
        requested = style
        self.active = active
        explicitBottomInset = bottomInset
    }

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.rForceBlurFallback) private var forceFallback
    @Environment(\.rCompactHeight) private var compact
    @Environment(\.rShellTabEdge) private var shellTabEdge

    /// The page's own bottom inset under the band (the journal's composer, the mini-player's room),
    /// read when the band runs under it.
    @State private var bottomInset: CGFloat = 0
    /// How far the scroll inside has travelled from rest, up to `blur.steps.wake` (a top edge only).
    /// Past that the value holds still, so a scroll re-renders nothing here.
    @State private var travel: CGFloat = 0

    private var style: RProgressiveBlurStyle {
        requested.inShell(shellTabEdge ?? (explicitBottomInset == nil ? nil : .tabBarBlend))
    }

    private var band: CGFloat {
        style.band(compact: compact)
    }

    func body(content: Content) -> some View {
        let colourOnly = reduceTransparency || forceFallback
        let wakes = style.edge == .top
        let underInsets = style.underPageInsets && style.edge == .bottom
        let explicitLayout = underInsets ? explicitBottomInset.map { RBottomBlurLayout(band: band, inset: $0) } : nil
        // Floating chrome the page didn't measure itself (the mini-player's room): the same shape. The
        // fade ends at the chrome's top and the colour is solid behind it down to the tabs, so rows
        // read until just above the mini-player and nothing shows around it (F141, F144).
        let measuredLayout = underInsets && explicitLayout == nil && bottomInset > 0
            ? RBottomBlurLayout(band: band, inset: bottomInset)
            : nil
        let layout = explicitLayout ?? measuredLayout
        content
            .modifier(SystemEdgeHidden(edge: style.edge))
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                RBlurSteps.travel(offset: wakes ? geometry.contentOffset.y + geometry.contentInsets.top : .infinity)
            } action: { _, now in
                travel = now
            }
            // at rest, and at the end of the scroll, the last row sits clear of the band
            .modifier(RestMargin(length: layout?.restMargin ?? (underInsets ? band : nil)))
            .overlay(alignment: style.edge == .top ? .top : .bottom) {
                RBlurBand(
                    style: layout.map { style.coveringBottomInset($0.offset) } ?? style,
                    band: layout?.height ?? band,
                    blur: active && !colourOnly,
                    colourOnly: colourOnly,
                    wake: wakes ? RBlurSteps.wake(travel: travel) : 1
                )
                // The inset is known (given, or measured): move the band down to the tabs and grow
                // it through that inset, rather than relying on safe-area expansion.
                .modifier(UnderBottomInset(on: underInsets && layout == nil))
                .offset(y: layout?.offset ?? RDimension.space0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .background {
                if underInsets, explicitLayout == nil {
                    // inside the safe area, so the proxy reports the inset (extended into it, it reports 0)
                    Color.clear
                        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { bottomInset = $0 }
                }
            }
    }
}

/// A bottom content margin for the scroll views inside, only when there is one to set.
struct RestMargin: ViewModifier {
    let length: CGFloat?

    func body(content: Content) -> some View {
        if let length {
            content.contentMargins(.bottom, length, for: .scrollContent)
        } else {
            content
        }
    }
}

/// The band anchored at the page's end, running under the page's own bottom inset so what sits
/// there (the composer, the mini-player) floats over the dissolving content.
private struct UnderBottomInset: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        if on {
            content.ignoresSafeArea(.container, edges: .bottom)
        } else {
            content
        }
    }
}

/// iOS 26's own scroll edge, switched off on the scroll views inside: the edge is ours (the
/// material steps), and left alone the system would draw its own over it.
struct SystemEdgeHidden: ViewModifier {
    let edge: VerticalEdge

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.scrollEdgeEffectHidden(true, for: edge == .top ? .top : .bottom)
        } else {
            content
        }
    }
}

/// The band itself: the material steps under the tint. The blur views stay in place and only
/// switch their effect off, so nothing is rebuilt as the band activates.
struct RBlurBand: View {
    let style: RProgressiveBlurStyle
    let band: CGFloat
    let blur: Bool
    /// Reduce Transparency (or the fallback switch): the tint carries the edge alone.
    let colourOnly: Bool
    /// 0 asleep (a top edge with nothing scrolled under it) to 1 awake: the share of the band that shows.
    let wake: CGFloat
    @Environment(\.rEdgeTuning) private var tuning

    var body: some View {
        // Waking, the edge grows out of the fixed thing it sits under: the colour ramp is squeezed
        // into the part that has woken, so its outer end is solid from the first point of scroll and
        // a row is never cut by a line; the steps slide in from the same side. Nothing is faded:
        // a material at part opacity stops blurring.
        let awake = band * wake
        ZStack(alignment: style.edge == .top ? .top : .bottom) {
            RStepBlur(
                edge: style.edge,
                maxRadius: style.maxRadius,
                zone: style.blurZone(in: band),
                active: blur,
                // a colour that never turns solid shows content to the band's end: blur it all the way
                through: (style.tint?.endOpacity ?? 0) < 1,
                slide: band - awake
            )
            .frame(height: band)
            // F276 Edge Lab only: gated on the lab's tuning (nil everywhere in the app), so no token or
            // preset can put a colour filter over the app's edges (F241)
            .modifier(RLabSaturation(amount: tuning != nil && style.anchorsToScreen ? style.saturation : 1))
            if let tint = tintForBand {
                tintGradient(tint, in: awake)
                    .frame(height: awake)
            }
        }
        .frame(height: band, alignment: style.edge == .top ? .top : .bottom)
        .frame(maxWidth: .infinity)
    }

    /// Carrying the edge alone, the tint must end fully opaque.
    private var tintForBand: RBlurTint? {
        guard colourOnly else { return style.tint }
        var tint = style.tint.map { tint in
            // HD edge B: Reduce Transparency draws the page's own colour, not the milk
            guard let page = style.colourOnlyTint else { return tint }
            var plain = tint
            plain.start = page
            plain.end = page
            return plain
        } ?? RBlurTint(
            start: RColor.backgroundCanvas,
            startOpacity: 0,
            end: RColor.backgroundCanvas,
            endOpacity: 1,
            from: .fraction(0),
            solidFrom: .fraction(1)
        )
        tint.endOpacity = 1
        return tint
    }

    private func tintGradient(_ tint: RBlurTint, in band: CGFloat) -> some View {
        let from = tint.from.resolved(in: band)
        let solidFrom = max(from, tint.solidFrom.resolved(in: band))
        // Stops run from the band's inner edge (0) to its outer edge (1); between `from` and
        // `solidFrom` the curve's stops are spread evenly (two for linear, 13 for fadeToCanvas).
        let curve = tint.curve.stops
        let ramp = curve.enumerated().map { index, opacity in
            let t = curve.count > 1 ? CGFloat(index) / CGFloat(curve.count - 1) : 1
            // start blends to end along the curve (two stops: start, then end, as before)
            let color = tint.start == tint.end ? tint.end : tint.start.mix(with: tint.end, by: opacity)
            return Gradient.Stop(
                color: color.opacity(tint.startOpacity + (tint.endOpacity - tint.startOpacity) * opacity),
                location: from + (solidFrom - from) * t
            )
        }
        let stops = [Gradient.Stop(color: tint.start.opacity(tint.startOpacity), location: 0)]
            + ramp
            + [Gradient.Stop(color: tint.end.opacity(tint.endOpacity), location: 1)]
        return LinearGradient(
            stops: stops,
            startPoint: style.edge == .bottom ? .top : .bottom,
            endPoint: style.edge == .bottom ? .bottom : .top
        )
    }
}

/// The Edge Lab's saturation over the blur (F276). At 1, as every app edge is, nothing is added to the band.
private struct RLabSaturation: ViewModifier {
    let amount: Double

    func body(content: Content) -> some View {
        if amount == 1 {
            content
        } else {
            content.saturation(amount)
        }
    }
}

/// The material steps, for SwiftUI.
private struct RStepBlur: UIViewRepresentable {
    let edge: VerticalEdge
    let maxRadius: CGFloat
    let zone: CGFloat
    let active: Bool
    let through: Bool
    let slide: CGFloat

    func makeUIView(context _: Context) -> RStepBlurView {
        RStepBlurView()
    }

    func updateUIView(_ view: RStepBlurView, context _: Context) {
        view.configure(edge: edge, maxRadius: maxRadius, zone: zone, active: active, through: through)
        view.slide = slide
    }
}
