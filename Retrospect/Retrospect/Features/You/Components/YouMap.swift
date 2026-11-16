//
//  YouMap.swift
//  V2.you · YO-1's map (Paper c:you-map/orbits/rest 1G6Z-0): the at-rest picture with its four names
//  (RYouMapRest, labels optional), a 390 × 360 window centred on the 354 column so it bleeds past the margins,
//  and a 44 target on each named orb. RYouMapRest is leased to SI.fidelity, so it is used as it is, never
//  edited (DISCREPANCIES YO-D19); the orb centres below are Paper's (1G75-0 … 1G78-0, the same in 1F5K-0).
//  A tap opens that node's sheet (YO-4); with no `open` the orbs are only the picture.
//
import SwiftUI

struct YouMap: View {
    /// Opens a named orb (by its name); nil: the map is only a picture.
    var open: ((String) -> Void)?
    var labels = true
    /// F256: the live map's labels, from the areas Retro holds (`YouModel.mapLabels`), one per orb in
    /// Paper's label places; they fade in when they arrive. Used only where Paper's sample names are off.
    var areaLabels: [String] = []
    @Environment(\.rCompactHeight) private var compact
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if DEBUG
    @Environment(\.youMapLabelFrame) private var reportLabelFrame
    #endif

    /// As on the splash: 0.78 on a short phone (build notes), 0.6 at accessibility sizes so the rows
    /// under it keep their room; the 44 targets never shrink.
    private var scale: CGFloat {
        typeSize.isAccessibilitySize ? 0.6 : (compact ? 0.78 : 1)
    } // literal-ok: map scales, as SignInScreen

    /// Paper's window onto the drawing (1G6Z-0) and the column it centres on (1G6Y-0).
    static let window = CGSize(width: 390, height: 360) // literal-ok: Paper 1G6Z-0

    /// Centre of each frosted orb in the drawing, by name (Paper 1G78-0, 1G77-0, 1G76-0, 1G75-0: 44 orbs).
    static let orbCentres: [String: CGPoint] = [
        "maya": CGPoint(x: 115, y: 134), "running": CGPoint(x: 265, y: 121),
        "the river": CGPoint(x: 275, y: 226), "work": CGPoint(x: 125, y: 239),
    ] // literal-ok: Paper orb centres

    var body: some View {
        // the column's width and the map's height only: the wider window sits in an overlay, which bleeds
        // past the margins without widening the page (a fixed 390 child would push the whole page right)
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: Self.window.height * scale)
            .overlay(alignment: .top) { window }
    }

    private var window: some View {
        ZStack(alignment: .topLeading) {
            RYouMapRest(scale: scale, labels: labels)
            if !labels {
                // keyed by orb, so a label never slides to another orb when the ranking moves: the words
                // change in place (#399)
                ForEach(Array(zip(RYouMapRest.names.indices, areaLabels)), id: \.0) { index, label in
                    let corner = RYouMapRest.names[index].1
                    // as Paper's sample names (RYouMapRest): Geist 11 in text.secondary, the picture's size
                    Text(label)
                        .rText(.mapName)
                        .foregroundStyle(RColor.textSecondary)
                        .padding(.vertical, RDimension.sizeBorderRing)
                        .padding(.horizontal, RDimension.space1)
                        .frame(width: (Self.window.width - corner.x) * scale, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .dynamicTypeSize(.large)
                        // as the sample names in the picture: the orbs open nothing here, so not read
                        .accessibilityHidden(true)
                        .offset(x: corner.x * scale, y: corner.y * scale)
                        #if DEBUG
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { reportLabelFrame?(label, $0) }
                        #endif
                        .transition(reduceMotion ? .opacity : .opacity.animation(RMotion.standard(RNumber.motionDurationSlow)))
                }
            }
            if let open {
                ForEach(RYouMapRest.names, id: \.0) { name, _ in
                    if let centre = Self.orbCentres[name] {
                        Button { open(name) } label: {
                            Color.clear
                                .frame(width: RDimension.sizeTouchTarget, height: RDimension.sizeTouchTarget)
                                .contentShape(Circle())
                        }
                        .rButtonStyle(.plain)
                        .accessibilityLabel(name)
                        .accessibilityHint("opens what i know about them")
                        .offset(
                            x: centre.x * scale - RDimension.sizeTouchTarget / 2,
                            y: centre.y * scale - RDimension.sizeTouchTarget / 2
                        )
                    }
                }
            }
        }
        .frame(width: Self.window.width * scale, height: Self.window.height * scale, alignment: .topLeading)
        .clipped()
        // the labels fade in where they will stay: nothing else on the page moves for them
        .animation(reduceMotion ? nil : RMotion.standard(RNumber.motionDurationSlow), value: areaLabels)
    }
}

#if DEBUG
extension EnvironmentValues {
    /// The complete annotation bounds before the map clips them; observed only by hosted layout tests.
    @Entry var youMapLabelFrame: ((String, CGRect) -> Void)?
}
#endif
