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
    static func clear(_ edge: VerticalEdge) -> CGFloat {
        edge == .top ? RDimension.blurEdgeClearTop : RDimension.blurEdgeClearBottom
    }

    /// The band's height: from its clear end to the screen's edge.
    func height(_ edge: VerticalEdge) -> CGFloat {
        max(0, outside) + max(0, inset) + Self.clear(edge)
    }

    /// How far the band is pushed out from the view's own (safe) edge to reach the screen's.
    var offset: CGFloat {
        max(0, outside) + max(0, inset)
    }

    /// The style drawn in that band: the ramp over `blur.edge.ramp`, then held to the screen's edge.
    func style(from style: RProgressiveBlurStyle) -> RProgressiveBlurStyle {
        var anchored = style
        let height = height(style.edge)
        anchored.band = height
        anchored.bandCompact = nil
        anchored.tint?.from = .fraction(0)
        anchored.tint?.solidFrom = .fromOuterEdge(max(0, height - RDimension.blurEdgeRamp))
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
    @State private var anchor = REdgeAnchor()

    func body(content: Content) -> some View {
        let edge = style.edge
        let colourOnly = reduceTransparency || forceFallback
        let screen = REdgeAnchor.screenHeight
        let given = max(0, bottomInset ?? 0)
        content
            .modifier(SystemEdgeHidden(edge: edge))
            // at rest, and at the end of the scroll, the last row sits clear of the band
            .modifier(RestMargin(length: edge == .bottom ? REdgeAnchor.clear(edge) : nil))
            .overlay(alignment: edge == .top ? .top : .bottom) {
                RBlurBand(
                    style: anchor.style(from: style),
                    band: anchor.height(edge),
                    blur: active && !colourOnly,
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
