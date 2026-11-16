//
//  REdgeTuning.swift
//  F276 item 12: the Edge Lab's live values for a page's two edges (REdgeAnchor.swift), passed down as
//  `\.rEdgeTuning`. nil everywhere in the app, where every edge draws from the F241 tokens; the lab sets it
//  over a real page so the founder can tune the top and the bottom apart and export what he picks.
//
import SwiftUI

/// One page's edges as numbers: what the tokens say today (`tokens`), or what the Edge Lab has on its sliders.
struct REdgeTuning: Equatable, Sendable, Codable {
    struct Edge: Equatable, Sendable, Codable {
        /// How far past the chrome (the title, the tabs, the box) the colour starts: `blur.edge.clearTop|Bottom`.
        var reach: Double
        /// How far the colour takes to go from clear to its strongest: `blur.edge.ramp`.
        var ramp: Double
        /// The page colour at the very edge (the status bar, behind the tabs): `blur.edge.peak|peakBottom`.
        var opacity: Double
        /// The ramp's shape: 1 is `gradient.fadeToCanvas`; under 1 it rises sooner, over 1 later.
        var curve: Double
        /// The blur at its strongest, in points: `blur.tab.max`. The material steps scale under it.
        var blur: Double
        /// The blur's colour strength: 1 keeps the content's colour (F241).
        var saturation: Double
    }

    var top: Edge
    var bottom: Edge

    func edge(_ edge: VerticalEdge) -> Edge {
        edge == .top ? top : bottom
    }

    /// The F241 tokens, as the app draws them.
    static let tokens = Self(
        top: Edge(
            reach: RDimension.blurEdgeClearTop, ramp: RDimension.blurEdgeRamp, opacity: RNumber.blurEdgePeak,
            curve: 1, blur: RDimension.blurTabMax, saturation: 1
        ),
        bottom: Edge(
            reach: RDimension.blurEdgeClearBottom, ramp: RDimension.blurEdgeRamp, opacity: RNumber.blurEdgePeakBottom,
            curve: 1, blur: RDimension.blurTabMax, saturation: 1
        )
    )
}

extension RProgressiveBlurStyle {
    /// This page edge with the lab's values on it (the band's height and ramp are the anchor's).
    func tuned(_ edge: REdgeTuning.Edge) -> Self {
        var tuned = self
        tuned.maxRadius = edge.blur
        tuned.saturation = edge.saturation
        tuned.tint?.endOpacity = edge.opacity
        tuned.tint?.curve = edge.curve == 1 ? .fadeToCanvas : .shaped(edge.curve)
        return tuned
    }
}

extension EnvironmentValues {
    /// The Edge Lab's values for the page edges below; nil (the tokens) everywhere in the app.
    @Entry var rEdgeTuning: REdgeTuning?
}
