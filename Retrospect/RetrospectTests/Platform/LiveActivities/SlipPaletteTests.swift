//
//  SlipPaletteTests.swift
//  L-live: the widget extension's copy of the slip's tokens (LiveActivities/SlipPalette.swift)
//  must equal the design system's, light and dark, so the Live Activities never drift.
//
import SwiftUI
@testable import Retrospect
import Testing
import UIKit

@Suite(.timeLimit(.minutes(1)))
struct SlipPaletteTests {
    private func rgba(_ color: Color, _ style: UIUserInterfaceStyle) -> [CGFloat] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b, a].map { ($0 * 1000).rounded() }
    }

    @Test("every slip colour is its token, in light and in dark")
    func colours() {
        let pairs: [(String, Color, Color)] = [
            ("surfaceSecondaryAction", SlipPalette.surfaceSecondaryAction, RColor.surfaceSecondaryAction),
            ("textPrimary", SlipPalette.textPrimary, RColor.textPrimary),
            ("textLabel", SlipPalette.textLabel, RColor.textLabel),
            ("mapEdge", SlipPalette.mapEdge, RColor.mapEdge),
            ("statusDanger", SlipPalette.statusDanger, RColor.statusDanger),
            ("statusSuccess", SlipPalette.statusSuccess, RColor.statusSuccess),
            ("inkDefault", SlipPalette.inkDefault, RColor.inkDefault),
            ("glowPrimaryGradientTop", SlipPalette.glowPrimaryGradientTop, RColor.glowPrimaryGradientTop),
            ("glowPrimaryGradientBottom", SlipPalette.glowPrimaryGradientBottom, RColor.glowPrimaryGradientBottom),
            ("accentDefault", SlipPalette.accentDefault, RColor.accentDefault),
            ("playerProgress", SlipPalette.playerProgress, RColor.playerProgress),
        ]
        for (name, slip, token) in pairs {
            for style in [UIUserInterfaceStyle.light, .dark] {
                #expect(rgba(slip, style) == rgba(token, style), "\(name) drifted from its token")
            }
        }
    }

    @Test("motion and spacing are the tokens'")
    func numbers() {
        #expect(SlipMotion.durationSlow == RNumber.motionDurationSlow)
        #expect(SlipMotion.durationBase == RNumber.motionDurationBase)
        #expect(SlipMotion.durationBase + SlipMotion.durationSlow < 2, "a whole change stays under Apple's 2 s")
        #expect(SlipSpace.space1 == RDimension.space1 && SlipSpace.space2 == RDimension.space2)
        #expect(SlipSpace.space4 == RDimension.space4 && SlipSpace.space5 == RDimension.space5)
        #expect(SlipSpace.dash == RDimension.sizeInferenceDash)
    }
}
