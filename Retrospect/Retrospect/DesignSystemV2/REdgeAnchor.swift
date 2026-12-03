//
//  REdgeAnchor.swift
//  A page's edges (docs/design/progressive-blur.md; founder's pick 14 Nov, F160 and F177): the band
//  is anchored to the screen's own edge, strongest at the status bar and behind the tabs, clear
//  just past the title and just above the mini-player, and never solid.
//
import SwiftUI
import UIKit

/// Where a screen-anchored band sits. Pure, so tests pin it.
struct REdgeAnchor: Equatable, Sendable {
    /// From the view's outer edge to the screen's.
    var outside: CGFloat = 0
    /// The view's own inset at that edge (the mini-player's room, the journal's box).
    var inset: CGFloat = 0

    /// How far past the chrome the band is clear.
    /// F556 (founder, 3 Dec: "the blur doesn't eat into the top of any element … everything needs to be at the same
    /// height"): the top band is clear from `blur.edge.clearTop` under the title, the one line where every tab page's
    /// first element rests (`rFirstRowRest`), so nothing at rest is blurred or faded. F553's softness is the ramp and
    /// the peak, the same as the bottom's; only the bottom's reach is longer, for the mini-player and the box.
    static func clear(_ edge: VerticalEdge) -> CGFloat {
        edge == .top ? RDimension.blurEdgeClearTop : RDimension.blurEdgeClearBottom
    }

    /// F556: where a tab page's first element rests under its title, on every page: at the top band's clear end.
    static let firstRowRest = RDimension.blurEdgeClearTop

    /// The band's height: from its clear end to the screen's edge. `clear` is the Edge Lab's reach (F276).
    /// `collapse` is kept for callers; since F553 the band is the same whether a title is large or small.
    func height(_ edge: VerticalEdge, clear: CGFloat? = nil, collapse _: CGFloat = 0) -> CGFloat {
        // F553: the band no longer shortens or hardens when a title collapses; it stays as soft as the bottom
        max(0, outside) + max(0, inset) + (clear ?? Self.clear(edge))
    }

    /// The progress, held to 0...1 (a spring overshoots a little past either end).
    static func progress(_ collapse: CGFloat) -> CGFloat {
        min(1, max(0, collapse))
    }

    /// How far the band is pushed out from the view's own (safe) edge to reach the screen's.
    var offset: CGFloat {
        max(0, outside) + max(0, inset)
    }

    /// The style drawn in that band: the ramp over `blur.edge.ramp`, then held to the screen's edge.
    /// `clear` and `ramp` are the Edge Lab's (F276); nil and the token everywhere in the app.
    /// `collapse` is kept for callers; since F553 a small title doesn't harden the band.
    func style(
        from style: RProgressiveBlurStyle,
        clear: CGFloat? = nil,
        ramp: CGFloat = RDimension.blurEdgeRamp,
        collapse: CGFloat = 0
    ) -> RProgressiveBlurStyle {
        var anchored = style
        let height = height(style.edge, clear: clear, collapse: collapse)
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
struct REdgeAnchoredModifier: ViewModifier, Animatable {
    let style: RProgressiveBlurStyle
    let active: Bool
    /// Floating chrome the page measured itself (the journal's box), on top of its safe-area inset.
    let bottomInset: CGFloat?
    /// F541 V1: the journal title's progress, 0 rest to 1 small; it moves on the title's own spring.
    var collapse: CGFloat = 0

    var animatableData: CGFloat {
        get { collapse }
        set { collapse = newValue }
    }

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.rForceBlurFallback) private var forceFallback
    /// F276: the Edge Lab's values; nil in the app (the tokens).
    @Environment(\.rEdgeTuning) private var tuning
    @State private var anchor = REdgeAnchor()
    /// F555 (founder, 3 Dec: "goals and You and journaling … should have a blur as well as the fade, not just the
    /// fade"): the material is laid whenever the edge is on, whether or not the rows fit. This undoes PERF-AUDIT-1 A4
    /// (F381), which kept the colour ramp alone on a page whose rows fit: such a page pays the band's backdrop blur
    /// passes again. Reduce Transparency still draws the colour alone.
    static func blurs(active: Bool, colourOnly: Bool) -> Bool {
        active && !colourOnly
    }

    func body(content: Content) -> some View {
        let edge = style.edge
        let colourOnly = reduceTransparency || forceFallback
        let screen = REdgeAnchor.screenHeight
        let given = max(0, bottomInset ?? 0)
        let tuned = tuning?.edge(edge)
        let clear = tuned.map { CGFloat($0.reach) }
        let ramp = tuned.map { CGFloat($0.ramp) } ?? RDimension.blurEdgeRamp
        content
            .modifier(SystemEdgeHidden(edge: edge))
            // at rest, and at the end of the scroll, the last row sits clear of the band
            .modifier(RestMargin(length: edge == .bottom ? clear ?? REdgeAnchor.clear(edge) : nil))
            .overlay(alignment: edge == .top ? .top : .bottom) {
                RBlurBand(
                    style: anchor.style(from: tuned.map { style.tuned($0) } ?? style, clear: clear, ramp: ramp, collapse: collapse),
                    band: anchor.height(edge, clear: clear, collapse: collapse),
                    blur: Self.blurs(active: active, colourOnly: colourOnly),
                    colourOnly: colourOnly,
                    wake: 1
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
    static func pageBottom(tint surface: Color = RColor.backgroundCanvas) -> Self {
        var style = tabBarBlend
        style.tint?.start = surface
        style.tint?.end = surface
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
    /// `collapse` (0...1) is the page title's progress: the journal's on focus (F541 V1), the tab pages' on scroll
    /// (F548, RTitleCollapse); a page without a collapsing title leaves it at rest.
    func rPageEdges(active: Bool = true, surface: Color? = RColor.backgroundCanvas, collapse: CGFloat = 0) -> some View {
        scrollClipDisabled()
            .rProgressiveBlur(.pageTop(tint: surface), active: active, collapse: collapse)
            .rProgressiveBlur(.pageBottom(tint: surface ?? RColor.backgroundCanvas), active: active)
    }

    /// A clipped scroll view's two edges (F244): a sheet's list, or a page's list between fixed
    /// controls (first run). Bands at its own top and bottom on `surface` (a sheet's is raised), the
    /// same ramp and strength as a page's edges.
    func rInsetEdges(active: Bool = true, surface: Color = RColor.backgroundRaised) -> some View {
        rProgressiveBlur(.insetTop(tint: surface), active: active)
            .rProgressiveBlur(.insetBottom(tint: surface), active: active)
    }
}
