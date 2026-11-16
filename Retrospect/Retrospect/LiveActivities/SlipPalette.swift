//
//  SlipPalette.swift
//  L-live: the few design tokens the slip uses, for the widget extension, which can't take the
//  whole generated Tokens.swift (it needs app-only types). Each value is copied exactly from
//  DesignSystemV2/Generated/Tokens.swift (same name as the RColor / RMotion / RDimension token);
//  `SlipPaletteTests` fails the moment one drifts. Never edit a value here: change the token.
//
import SwiftUI
import UIKit

private func dynamic(_ light: UIColor, _ dark: UIColor) -> Color {
    Color(UIColor { $0.userInterfaceStyle == .dark ? dark : light })
}

enum SlipPalette {
    /// The second-most-important action (the cream button).
    static let surfaceSecondaryAction = dynamic(
        UIColor(red: 0.9686, green: 0.9529, blue: 0.9333, alpha: 1),
        UIColor(red: 0.1412, green: 0.1333, blue: 0.1216, alpha: 1)
    )
    /// Headlines and the words people read.
    static let textPrimary = dynamic(UIColor(red: 0.0706, green: 0.0706, blue: 0.0706, alpha: 1), UIColor(red: 0.9294, green: 0.9176, blue: 0.8941, alpha: 1))
    /// Every monospace label: buttons on neutral surfaces, metadata, prices, times. (AA: 5:1 light on canvas, 4.5:1 on controls; dark shares secondary.)
    static let textLabel = dynamic(UIColor(red: 0.4118, green: 0.4039, blue: 0.3961, alpha: 1), UIColor(red: 0.6627, green: 0.6471, blue: 0.6196, alpha: 1))
    /// A link between two things.
    static let mapEdge = dynamic(UIColor(red: 0.7765, green: 0.7608, blue: 0.7451, alpha: 1), UIColor(red: 0.3059, green: 0.2941, blue: 0.2745, alpha: 1))
    /// Something failed, or will be destroyed.
    static let statusDanger = dynamic(UIColor(red: 0.651, green: 0.0902, blue: 0.0706, alpha: 1), UIColor(red: 0.9412, green: 0.3922, blue: 0.3686, alpha: 1))
    /// Something worked.
    static let statusSuccess = dynamic(UIColor(red: 0.2745, green: 0.4549, blue: 0.2431, alpha: 1), UIColor(red: 0.498, green: 0.7608, blue: 0.5412, alpha: 1))
    /// Solid dark actions, when one must read as ink rather than sky.
    static let inkDefault = dynamic(UIColor(red: 0.0706, green: 0.0706, blue: 0.0706, alpha: 1), UIColor(red: 0.9294, green: 0.9176, blue: 0.8941, alpha: 1))
    /// Top of the lit gradient.
    static let glowPrimaryGradientTop = dynamic(
        UIColor(red: 0.2627, green: 0.7176, blue: 1, alpha: 1),
        UIColor(red: 0.2275, green: 0.6627, blue: 0.9333, alpha: 1)
    )
    /// Bottom of the lit gradient.
    static let glowPrimaryGradientBottom = dynamic(
        UIColor(red: 0.1569, green: 0.6, blue: 0.8745, alpha: 1),
        UIColor(red: 0.1333, green: 0.5294, blue: 0.7804, alpha: 1)
    )
    /// The one accent: the single most important thing on a screen.
    static let accentDefault = dynamic(UIColor(red: 0.1843, green: 0.6588, blue: 0.9412, alpha: 1), UIColor(red: 0.2627, green: 0.7176, blue: 1, alpha: 1))
    /// How far through an episode or brief you are. (3.6:1 against the track: WCAG 1.4.11.)
    static let playerProgress = dynamic(UIColor(red: 0.1216, green: 0.4902, blue: 0.7294, alpha: 1), UIColor(red: 0.498, green: 0.8039, blue: 1, alpha: 1))
}

/// RMotion and RNumber, as the slip uses them.
enum SlipMotion {
    /// RMotion.pop: delight, used rarely (the filed stamp).
    static let pop: Animation = .spring(response: 0.35, dampingFraction: 0.6)
    /// RMotion.standard: things arriving.
    static func standard(_ duration: Double) -> Animation {
        .timingCurve(0.16, 1, 0.3, 1, duration: duration)
    }

    /// RMotion.exit: things leaving.
    static func exit(_ duration: Double) -> Animation {
        .timingCurve(0.4, 0, 1, 1, duration: duration)
    }

    /// RNumber.motionDurationBase.
    static let durationBase: Double = 0.2
    /// RNumber.motionDurationSlow.
    static let durationSlow: Double = 0.28
}

/// RDimension, as the slip uses it.
enum SlipSpace {
    static let space1: CGFloat = 4
    static let space2: CGFloat = 8
    static let space4: CGFloat = 16
    static let space5: CGFloat = 20
    /// RDimension.sizeInferenceDash.
    static let dash: CGFloat = 4
}
