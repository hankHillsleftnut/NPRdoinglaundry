//
//  AppearancePreference.swift
//  G.appearance (change 26, F88; Paper "6 · Settings" frame 1): light, dark or auto (the phone's own setting).
//  Kept on the phone (UserDefaults), applied to every window of the app as its interface style, so sheets,
//  covers and the system's own pieces (the keyboard, menus) follow it too. Auto is the default and changes nothing.
//  Dark keeps today's dark colours exactly (DESIGN-TASTE §3): this only picks which of the two the app shows.
//
import SwiftUI
import UIKit

enum AppearancePreference: String, CaseIterable, Hashable {
    case light, dark, auto

    static let key = "settings.appearance"

    var style: UIUserInterfaceStyle {
        switch self {
        case .light: .light
        case .dark: .dark
        case .auto: .unspecified
        }
    }

    /// What is saved now; auto when nothing (or something unknown) is.
    static func saved(in defaults: UserDefaults = .standard) -> AppearancePreference {
        defaults.string(forKey: key).flatMap(AppearancePreference.init(rawValue:)) ?? .auto
    }

    /// At launch: the saved choice, before the first frame of the new root.
    @MainActor
    static func applySaved(in defaults: UserDefaults = .standard) {
        apply(saved(in: defaults), animated: false)
    }

    /// Every window of the app takes `preference`; on a pick, the change cross-fades (Reduce Motion: at once).
    @MainActor
    static func apply(_ preference: AppearancePreference, animated: Bool = true) {
        let fade = animated && !UIAccessibility.isReduceMotionEnabled
        for window in windows {
            guard window.overrideUserInterfaceStyle != preference.style else { continue }
            if fade {
                UIView.transition(with: window, duration: RNumber.motionDurationBase, options: .transitionCrossDissolve) {
                    window.overrideUserInterfaceStyle = preference.style
                }
            } else {
                window.overrideUserInterfaceStyle = preference.style
            }
        }
    }

    @MainActor
    private static var windows: [UIWindow] {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
    }
}
