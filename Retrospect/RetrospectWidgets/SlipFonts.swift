//
//  SlipFonts.swift
//  L-live: the extension's own copy of the slip's three font files (Exposure −10, Geist regular and
//  medium), listed in the extension's Info.plist (UIAppFonts) and also registered once at launch, as a
//  fallback. The app registers its fonts itself.
//

import CoreText
import Foundation

enum SlipFonts {
    static let files = ["ExposureTrial-Minus10", "GeistSans-Regular", "GeistSans-Medium", "GeistSans-SemiBold"]

    static func register() {
        for name in files {
            guard let url = Bundle.main.url(forResource: name, withExtension: "otf") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}
